import Foundation
import os
import Testing
@testable import Klip

@MainActor
struct AppModelLifecycleTests {
    private final class MockTrustState: Sendable {
        private let storage: OSAllocatedUnfairLock<Bool>

        init(trusted: Bool) {
            self.storage = OSAllocatedUnfairLock(initialState: trusted)
        }

        var trusted: Bool {
            get { storage.withLock { $0 } }
            set { storage.withLock { $0 = newValue } }
        }
    }

    nonisolated private final class FakeEngineTracker: Sendable {
        struct State: Sendable {
            var queuedOutcomes: [Result<Void, LiveEngineError>]
            var fallbackOutcome: Result<Void, LiveEngineError>
            var startAttempts: Int = 0
            var stopCount: Int = 0
        }

        private let storage: OSAllocatedUnfairLock<State>

        init(
            queuedOutcomes: [Result<Void, LiveEngineError>] = [],
            fallbackOutcome: Result<Void, LiveEngineError> = .success(())
        ) {
            self.storage = OSAllocatedUnfairLock(
                initialState: State(queuedOutcomes: queuedOutcomes, fallbackOutcome: fallbackOutcome)
            )
        }

        var startAttempts: Int {
            storage.withLock { $0.startAttempts }
        }

        var stopCount: Int {
            storage.withLock { $0.stopCount }
        }

        func setOutcome(_ outcome: Result<Void, LiveEngineError>) {
            storage.withLock { state in
                state.queuedOutcomes.removeAll()
                state.fallbackOutcome = outcome
            }
        }

        func nextStartResult() -> Result<Void, LiveEngineError> {
            storage.withLock { state in
                state.startAttempts += 1
                if !state.queuedOutcomes.isEmpty {
                    return state.queuedOutcomes.removeFirst()
                }
                return state.fallbackOutcome
            }
        }

        func recordStop() {
            storage.withLock { $0.stopCount += 1 }
        }
    }

    nonisolated private final class FakeLiveEngine: LiveEngineControlling, @unchecked Sendable {
        let sideEffects: AsyncStream<SessionSideEffect>
        var onObservedLayout: (@Sendable (LayoutID) -> Void)?

        private let tracker: FakeEngineTracker
        private let continuation: AsyncStream<SessionSideEffect>.Continuation

        init(tracker: FakeEngineTracker) {
            self.tracker = tracker
            var captured: AsyncStream<SessionSideEffect>.Continuation!
            self.sideEffects = AsyncStream { continuation in
                captured = continuation
            }
            self.continuation = captured
        }

        func start() throws {
            try tracker.nextStartResult().get()
        }

        func stop() {
            tracker.recordStop()
            continuation.finish()
        }

        func update(settings: KlipSettings) {}
        func update(frontmost app: AppIdentity?) {}
        func update(activeLayout layout: LayoutID?) {}
        func notifyInputSourceSwitched() {}
        func seedPastedConversion(
            original: String,
            replacement: String,
            sourceLayout: LayoutID,
            targetLayout: LayoutID
        ) {}
    }

    private func makeIsolatedSettings() -> (store: SettingsStore, cleanup: () -> Void) {
        let suiteName = "thrxpt.Klip.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        return (SettingsStore(defaults: defaults), { defaults.removePersistentDomain(forName: suiteName) })
    }

    private func makeHarness(
        trusted: Bool,
        queuedOutcomes: [Result<Void, LiveEngineError>] = [],
        fallbackOutcome: Result<Void, LiveEngineError> = .success(()),
        pollInterval: Duration = .milliseconds(15),
        retryDelays: [Duration] = [.milliseconds(15), .milliseconds(15), .milliseconds(15)]
    ) -> (model: AppModel, trust: MockTrustState, tracker: FakeEngineTracker, cleanup: () -> Void) {
        let trust = MockTrustState(trusted: trusted)
        let tracker = FakeEngineTracker(queuedOutcomes: queuedOutcomes, fallbackOutcome: fallbackOutcome)
        let (settings, cleanupSettings) = makeIsolatedSettings()
        let permissions = PermissionMonitor(
            trustChecker: { _ in trust.trusted },
            settingsOpener: {},
            authPromptWindowCounter: { 0 },
            pollInterval: pollInterval,
            promptFallbackDelay: .milliseconds(50)
        )
        let model = AppModel(
            startServices: true,
            settings: settings,
            permissions: permissions,
            engineFactory: { _, _, _, _, _ in FakeLiveEngine(tracker: tracker) },
            engineStartRetryDelays: retryDelays,
            runInTests: true
        )
        let cleanup: () -> Void = {
            model.stopEngine()
            cleanupSettings()
        }
        return (model, trust, tracker, cleanup)
    }

    private func waitUntil(
        timeout: Duration = .milliseconds(500),
        condition: @MainActor () -> Bool
    ) async -> Bool {
        let deadline = ContinuousClock.now + timeout
        while !condition() {
            if ContinuousClock.now >= deadline {
                return false
            }
            try? await Task.sleep(for: .milliseconds(10))
        }
        return true
    }

    @Test func transientEventTapFailureAfterFirstGrantRetriesAutomaticallyToRunning() async {
        let harness = makeHarness(
            trusted: false,
            queuedOutcomes: [
                .failure(.eventTapCreationFailed),
                .failure(.eventTapCreationFailed),
            ],
            fallbackOutcome: .success(()),
            pollInterval: .milliseconds(15),
            retryDelays: [.milliseconds(15), .milliseconds(15), .milliseconds(15)]
        )
        defer { harness.cleanup() }

        #expect(harness.model.status == .needsAccessibility)
        #expect(harness.tracker.startAttempts == 0)

        harness.model.permissions.requestPrompt()
        harness.trust.trusted = true

        let becameRunning = await waitUntil { harness.model.status == .running }
        #expect(becameRunning)
        #expect(harness.model.status == .running)
        #expect(harness.tracker.startAttempts == 3)
    }

    @Test func failedStartupIsNotClobberedToStartingByPassiveRefreshesOrMenuBarOpen() {
        let harness = makeHarness(
            trusted: true,
            fallbackOutcome: .failure(.eventTapCreationFailed),
            retryDelays: []
        )
        defer { harness.cleanup() }

        let expectedFailure = AppModel.EngineStatus.failed(
            LiveEngineError.eventTapCreationFailed.localizedDescription
        )
        #expect(harness.model.status == expectedFailure)

        harness.model.settings.mutate { $0.autoFixEnabled.toggle() }
        #expect(harness.model.status == expectedFailure)

        harness.model.refreshOnMenuBarOpen()
        #expect(harness.model.status == expectedFailure)
    }

    @Test func firstGrantDoesNotInvokeStartEngineTwiceBackToBack() {
        let harness = makeHarness(
            trusted: false,
            fallbackOutcome: .failure(.eventTapCreationFailed),
            retryDelays: [.milliseconds(200)]
        )
        defer { harness.cleanup() }

        harness.trust.trusted = true
        harness.model.permissions.refresh()

        #expect(harness.tracker.startAttempts == 1)
    }

    @Test func revokingPermissionDuringStartupRetryCancelsRetryAndResumesPolling() async {
        let harness = makeHarness(
            trusted: false,
            fallbackOutcome: .failure(.eventTapCreationFailed),
            pollInterval: .milliseconds(15),
            retryDelays: [.milliseconds(80)]
        )
        defer { harness.cleanup() }

        harness.trust.trusted = true
        harness.model.permissions.refresh()
        #expect(harness.model.status == .starting)
        #expect(harness.tracker.startAttempts == 1)

        harness.trust.trusted = false
        harness.model.permissions.refresh()
        #expect(harness.model.status == .needsAccessibility)

        try? await Task.sleep(for: .milliseconds(120))
        #expect(harness.tracker.startAttempts == 1)
        #expect(harness.model.status == .needsAccessibility)

        harness.tracker.setOutcome(.success(()))
        harness.trust.trusted = true

        let becameRunning = await waitUntil { harness.model.status == .running }
        #expect(becameRunning)
        #expect(harness.model.status == .running)
        #expect(harness.tracker.startAttempts == 2)
    }

    @Test func menuBarOpenRecoversAfterExhaustedStartupFailure() async {
        let harness = makeHarness(
            trusted: true,
            queuedOutcomes: [
                .failure(.eventTapCreationFailed),
                .failure(.eventTapCreationFailed),
            ],
            fallbackOutcome: .success(()),
            retryDelays: [.milliseconds(10)]
        )
        defer { harness.cleanup() }

        let expectedFailure = AppModel.EngineStatus.failed(
            LiveEngineError.eventTapCreationFailed.localizedDescription
        )
        let failed = await waitUntil { harness.model.status == expectedFailure }
        #expect(failed)

        harness.model.refreshOnMenuBarOpen()
        #expect(harness.model.status == .running)
        #expect(harness.tracker.startAttempts == 3)
    }

    @Test func restartEngineCancelsPendingRetryAndStartsImmediately() {
        let harness = makeHarness(
            trusted: false,
            queuedOutcomes: [.failure(.eventTapCreationFailed)],
            fallbackOutcome: .success(()),
            retryDelays: [.seconds(5)]
        )
        defer { harness.cleanup() }

        harness.trust.trusted = true
        harness.model.permissions.refresh()
        #expect(harness.model.status == .starting)
        #expect(harness.tracker.startAttempts == 1)

        harness.model.restartEngine()
        #expect(harness.model.status == .running)
        #expect(harness.tracker.startAttempts == 2)
    }
}
