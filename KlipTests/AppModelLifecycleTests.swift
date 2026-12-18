import Foundation
import os
import Testing
@testable import Klip

@MainActor
@Suite(.serialized)
struct AppModelLifecycleTests {
    private final class MockThaiDictionaryState: Sendable {
        struct Snapshot: Sendable {
            var available: Bool
            var callCount: Int = 0
        }

        private let storage: OSAllocatedUnfairLock<Snapshot>

        init(available: Bool) {
            self.storage = OSAllocatedUnfairLock(initialState: Snapshot(available: available))
        }

        var available: Bool {
            get { storage.withLock { $0.available } }
            set { storage.withLock { $0.available = newValue } }
        }

        var callCount: Int {
            storage.withLock { $0.callCount }
        }

        func check() -> Bool {
            storage.withLock { state in
                state.callCount += 1
                return state.available
            }
        }
    }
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
    }

    nonisolated private final class FakeLiveEngine: LiveEngineControlling, @unchecked Sendable {
        let sideEffects: AsyncStream<SessionSideEffect>
        var onObservedLayout: (@Sendable (LayoutID) -> Void)?

        private let tracker: FakeEngineTracker
        private let continuation: AsyncStream<SessionSideEffect>.Continuation

        init(tracker: FakeEngineTracker) {
            self.tracker = tracker
            let (stream, continuation) = AsyncStream<SessionSideEffect>.makeStream()
            self.sideEffects = stream
            self.continuation = continuation
        }

        func start() throws {
            try tracker.nextStartResult().get()
        }

        func stop() {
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
            targetLayout: LayoutID,
            pendingUnlearn: String?
        ) {}

        func emit(_ effect: SessionSideEffect) {
            continuation.yield(effect)
        }
    }

    private func makeHarness(
        trusted: Bool,
        queuedOutcomes: [Result<Void, LiveEngineError>] = [],
        fallbackOutcome: Result<Void, LiveEngineError> = .success(()),
        pollInterval: Duration = .milliseconds(15),
        retryDelays: [Duration] = [.milliseconds(15), .milliseconds(15), .milliseconds(15)],
        thaiDictionaryChecker: (@Sendable () -> Bool)? = nil,
        thaiDictionaryPollInterval: Duration = AppModel.defaultThaiDictionaryPollInterval,
        thaiDictionaryMaxPollAttempts: Int = AppModel.defaultThaiDictionaryMaxPollAttempts
    ) -> (model: AppModel, trust: MockTrustState, tracker: FakeEngineTracker, cleanup: () -> Void) {
        let trust = MockTrustState(trusted: trusted)
        let tracker = FakeEngineTracker(queuedOutcomes: queuedOutcomes, fallbackOutcome: fallbackOutcome)
        let suiteName = "thrxpt.Klip.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings = SettingsStore(defaults: defaults)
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
            thaiDictionaryChecker: thaiDictionaryChecker,
            thaiDictionaryPollInterval: thaiDictionaryPollInterval,
            thaiDictionaryMaxPollAttempts: thaiDictionaryMaxPollAttempts
        )
        let cleanup: () -> Void = {
            model.stopEngine()
            defaults.removePersistentDomain(forName: suiteName)
        }
        return (model, trust, tracker, cleanup)
    }

    private func waitUntil(
        timeout: Duration = .seconds(5),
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

    @Test func transientEventTapFailureAfterFirstGrantRetriesToRunning() async {
        let harness = makeHarness(
            trusted: false,
            queuedOutcomes: [
                .failure(.eventTapCreationFailed),
                .failure(.eventTapCreationFailed),
            ]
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

    @Test func failedStartupSurvivesPassiveRefreshAndMenuBarOpen() {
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

    @Test func firstGrantStartsEngineOnce() {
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

    @Test func permissionRevocationCancelsStartupRetryAndResumesPolling() async {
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

    @Test func thaiDictionaryUnavailableRecoversViaPollingAndStopsPolling() async {
        let state = MockThaiDictionaryState(available: false)
        let harness = makeHarness(
            trusted: true,
            thaiDictionaryChecker: { state.check() },
            thaiDictionaryPollInterval: .milliseconds(15)
        )
        defer { harness.cleanup() }

        let becameUnavailable = await waitUntil { !harness.model.isThaiDictionaryAvailable }
        #expect(becameUnavailable)

        state.available = true
        let recovered = await waitUntil(timeout: .seconds(1)) { harness.model.isThaiDictionaryAvailable }
        #expect(recovered)

        let countAfterRecovery = state.callCount
        try? await Task.sleep(for: .milliseconds(60))
        #expect(state.callCount == countAfterRecovery)
    }

    @Test func thaiDictionaryRecoversOnMenuBarSettingsRestartAndNotification() async {
        let state = MockThaiDictionaryState(available: false)
        let harness = makeHarness(
            trusted: true,
            thaiDictionaryChecker: { state.check() },
            thaiDictionaryPollInterval: .seconds(60)
        )
        defer { harness.cleanup() }

        #expect(await waitUntil(timeout: .seconds(1)) { !harness.model.isThaiDictionaryAvailable })

        state.available = true
        harness.model.refreshOnMenuBarOpen()
        #expect(await waitUntil(timeout: .seconds(1)) { harness.model.isThaiDictionaryAvailable })

        let subcaseB = MockThaiDictionaryState(available: false)
        let harnessB = makeHarness(
            trusted: true,
            thaiDictionaryChecker: { subcaseB.check() },
            thaiDictionaryPollInterval: .seconds(60)
        )
        defer { harnessB.cleanup() }
        #expect(await waitUntil(timeout: .seconds(1)) { !harnessB.model.isThaiDictionaryAvailable })
        subcaseB.available = true
        harnessB.model.refreshOnSettingsOpen()
        #expect(await waitUntil(timeout: .seconds(1)) { harnessB.model.isThaiDictionaryAvailable })

        let subcaseC = MockThaiDictionaryState(available: false)
        let harnessC = makeHarness(
            trusted: true,
            thaiDictionaryChecker: { subcaseC.check() },
            thaiDictionaryPollInterval: .seconds(60)
        )
        defer { harnessC.cleanup() }
        #expect(await waitUntil(timeout: .seconds(1)) { !harnessC.model.isThaiDictionaryAvailable })
        subcaseC.available = true
        harnessC.model.restartEngine()
        #expect(await waitUntil(timeout: .seconds(1)) { harnessC.model.isThaiDictionaryAvailable })

        let subcaseD = MockThaiDictionaryState(available: true)
        let harnessD = makeHarness(
            trusted: true,
            thaiDictionaryChecker: { subcaseD.check() },
            thaiDictionaryPollInterval: .seconds(60)
        )
        defer { harnessD.cleanup() }
        #expect(await waitUntil(timeout: .seconds(1)) { subcaseD.callCount >= 1 && harnessD.model.isThaiDictionaryAvailable })
        subcaseD.available = false
        NotificationCenter.default.post(
            name: Notification.Name("DCSActiveDictionariesChangedNotification"),
            object: nil
        )
        #expect(await waitUntil(timeout: .seconds(1)) { !harnessD.model.isThaiDictionaryAvailable })

        subcaseD.available = true
        NotificationCenter.default.post(
            name: Notification.Name("DCSActiveDictionariesChangedNotification"),
            object: nil
        )
        #expect(await waitUntil(timeout: .seconds(1)) { harnessD.model.isThaiDictionaryAvailable })
    }

    @Test func thaiDictionaryPollingStopsAfterMaxAttempts() async {
        let state = MockThaiDictionaryState(available: false)
        let harness = makeHarness(
            trusted: true,
            thaiDictionaryChecker: { state.check() },
            thaiDictionaryPollInterval: .milliseconds(15),
            thaiDictionaryMaxPollAttempts: 3
        )
        defer { harness.cleanup() }

        let reachedCap = await waitUntil(timeout: .seconds(1)) { state.callCount == 4 }
        #expect(reachedCap)
        #expect(!harness.model.isThaiDictionaryAvailable)

        try? await Task.sleep(for: .milliseconds(80))
        #expect(state.callCount == 4)
    }

    @Test func thaiDictionaryRefreshOnSettingsOpenSkipsWhenAlreadyReady() async {
        let state = MockThaiDictionaryState(available: true)
        let harness = makeHarness(
            trusted: true,
            thaiDictionaryChecker: { state.check() },
            thaiDictionaryPollInterval: .seconds(60)
        )
        defer { harness.cleanup() }

        #expect(await waitUntil(timeout: .seconds(1)) { state.callCount == 1 && harness.model.isThaiDictionaryAvailable })

        harness.model.refreshOnSettingsOpen()
        try? await Task.sleep(for: .milliseconds(60))
        #expect(state.callCount == 1)
    }

    @MainActor
    private final class SpyAutoLearnNotifier: AutoLearnNotifying {
        var onUndoIgnore: (@MainActor (String) -> Void)?
        var notified: [(word: String, replacement: String)] = []
        var cancelled: [String] = []

        func notifyAutoLearned(word: String, replacement: String) {
            notified.append((word: word, replacement: replacement))
        }

        func cancelNotification(forWord word: String) {
            cancelled.append(word)
        }
    }

    @Test func autoLearnNotificationFiresRespectsSettingAndSupportsUndoAndUnlearn() async {
        let spy = SpyAutoLearnNotifier()
        let engineBox = OSAllocatedUnfairLock<FakeLiveEngine?>(initialState: nil)
        let trust = MockTrustState(trusted: true)
        let tracker = FakeEngineTracker()
        let suiteName = "thrxpt.Klip.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        let settings = SettingsStore(defaults: defaults)
        let permissions = PermissionMonitor(
            trustChecker: { _ in trust.trusted },
            settingsOpener: {},
            authPromptWindowCounter: { 0 },
            pollInterval: .milliseconds(15),
            promptFallbackDelay: .milliseconds(50)
        )
        let model = AppModel(
            startServices: true,
            settings: settings,
            permissions: permissions,
            engineFactory: { _, _, _, _, _ in
                let fake = FakeLiveEngine(tracker: tracker)
                engineBox.withLock { $0 = fake }
                return fake
            },
            autoLearnNotifier: spy
        )
        defer {
            model.stopEngine()
            defaults.removePersistentDomain(forName: suiteName)
        }

        let fake = engineBox.withLock { $0 }!
        let learnedRevert = FixSummary(
            original: "สวัสดี",
            replacement: "l;ylfu",
            sourceLayout: .thaiKedmanee,
            targetLayout: .latinQWERTY,
            origin: .auto,
            reverted: true,
            ignoreChange: .learned
        )

        fake.emit(.learnIgnore("l;ylfu"))
        fake.emit(.report(.reverted(learnedRevert)))

        let notifiedFirst = await waitUntil(timeout: .seconds(1)) {
            spy.notified.count == 1 && model.settings.value.ignoreList.contains("l;ylfu")
        }
        #expect(notifiedFirst)
        #expect(spy.notified.first?.word == "l;ylfu")
        #expect(spy.notified.first?.replacement == "สวัสดี")

        fake.emit(.unlearnIgnore("l;ylfu"))
        let unlearned = await waitUntil(timeout: .seconds(1)) {
            !model.settings.value.ignoreList.contains("l;ylfu") && spy.cancelled == ["l;ylfu"]
        }
        #expect(unlearned)

        model.settings.mutate { $0.notifyOnAutoLearn = false }
        fake.emit(.learnIgnore("8iy["))
        fake.emit(.report(.reverted(FixSummary(
            original: "ครับ",
            replacement: "8iy[",
            sourceLayout: .thaiKedmanee,
            targetLayout: .latinQWERTY,
            origin: .auto,
            reverted: true,
            ignoreChange: .learned
        ))))
        let learnedSecond = await waitUntil(timeout: .seconds(1)) {
            model.settings.value.ignoreList.contains("8iy[")
        }
        #expect(learnedSecond)
        try? await Task.sleep(for: .milliseconds(50))
        #expect(spy.notified.count == 1)

        spy.onUndoIgnore?("8iy[")
        #expect(!model.settings.value.ignoreList.contains("8iy["))
        #expect(spy.cancelled.last == "8iy[")
    }

    @Test func settingsDecodeDefaultsNotifyOnAutoLearnToTrue() throws {
        let json = Data(#"{"schemaVersion": 3}"#.utf8)
        let decoded = try JSONDecoder().decode(KlipSettings.self, from: json)
        #expect(decoded.notifyOnAutoLearn == true)
    }
}
