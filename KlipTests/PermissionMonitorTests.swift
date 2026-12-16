import Foundation
import os
import Testing
@testable import Klip

@MainActor
struct PermissionMonitorTests {
    private final class MockState: Sendable {
        struct Snapshot: Sendable {
            var trusted: Bool
            var promptArguments: [Bool] = []
            var visiblePromptWindows: Int = 0
            var showsDialogOnPrompt: Bool = false
        }

        private let storage: OSAllocatedUnfairLock<Snapshot>

        init(trusted: Bool = false) {
            self.storage = OSAllocatedUnfairLock(initialState: Snapshot(trusted: trusted))
        }

        var trusted: Bool {
            get { storage.withLock { $0.trusted } }
            set { storage.withLock { $0.trusted = newValue } }
        }

        var promptArguments: [Bool] {
            storage.withLock { $0.promptArguments }
        }

        var visiblePromptWindows: Int {
            storage.withLock { $0.visiblePromptWindows }
        }

        var showsDialogOnPrompt: Bool {
            get { storage.withLock { $0.showsDialogOnPrompt } }
            set { storage.withLock { $0.showsDialogOnPrompt = newValue } }
        }

        func checkTrust(prompt: Bool) -> Bool {
            storage.withLock { state in
                state.promptArguments.append(prompt)
                if prompt && state.showsDialogOnPrompt {
                    state.visiblePromptWindows += 1
                }
                return state.trusted
            }
        }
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

    @Test func requestPromptFallsBackToSystemSettingsWhenNoSystemDialogAppears() async {
        let state = MockState(trusted: false)
        var settingsOpenCount = 0

        let monitor = PermissionMonitor(
            trustChecker: { prompt in state.checkTrust(prompt: prompt) },
            settingsOpener: { settingsOpenCount += 1 },
            authPromptWindowCounter: { state.visiblePromptWindows },
            pollInterval: .milliseconds(20),
            promptFallbackDelay: .milliseconds(30)
        )

        monitor.requestPrompt()
        let opened = await waitUntil { settingsOpenCount == 1 }

        #expect(state.promptArguments.contains(true))
        #expect(monitor.didRequestAccess)
        #expect(opened)
        #expect(settingsOpenCount == 1)
    }

    @Test func requestPromptSkipsSettingsFallbackWhenSystemDialogAppears() async {
        let state = MockState(trusted: false)
        state.showsDialogOnPrompt = true
        var settingsOpenCount = 0

        let monitor = PermissionMonitor(
            trustChecker: { prompt in state.checkTrust(prompt: prompt) },
            settingsOpener: { settingsOpenCount += 1 },
            authPromptWindowCounter: { state.visiblePromptWindows },
            pollInterval: .milliseconds(20),
            promptFallbackDelay: .milliseconds(30)
        )

        monitor.requestPrompt()
        try? await Task.sleep(for: .milliseconds(90))

        #expect(settingsOpenCount == 0)
        #expect(monitor.didRequestAccess)
    }

    @Test func requestPromptPreservesOnGrantCallbackUntilPermissionIsGranted() async {
        let state = MockState(trusted: false)
        var grantCount = 0

        let monitor = PermissionMonitor(
            trustChecker: { prompt in state.checkTrust(prompt: prompt) },
            settingsOpener: {},
            authPromptWindowCounter: { 0 },
            pollInterval: .milliseconds(20),
            promptFallbackDelay: .milliseconds(30)
        )

        monitor.startPollingUntilGranted {
            grantCount += 1
        }
        monitor.requestPrompt()
        #expect(grantCount == 0)

        state.trusted = true
        let granted = await waitUntil { monitor.isAccessibilityGranted && grantCount == 1 }
        try? await Task.sleep(for: .milliseconds(40))

        #expect(granted)
        #expect(monitor.isAccessibilityGranted)
        #expect(!monitor.didRequestAccess)
        #expect(grantCount == 1)
    }

    @Test func openSystemSettingsPreservesOnGrantCallback() async {
        let state = MockState(trusted: false)
        var settingsOpenCount = 0
        var grantCount = 0

        let monitor = PermissionMonitor(
            trustChecker: { prompt in state.checkTrust(prompt: prompt) },
            settingsOpener: { settingsOpenCount += 1 },
            authPromptWindowCounter: { 0 },
            pollInterval: .milliseconds(20),
            promptFallbackDelay: .milliseconds(30)
        )

        monitor.startPollingUntilGranted {
            grantCount += 1
        }
        monitor.openSystemSettings()

        #expect(settingsOpenCount == 1)
        #expect(monitor.didRequestAccess)

        state.trusted = true
        let granted = await waitUntil { monitor.isAccessibilityGranted && grantCount == 1 }
        try? await Task.sleep(for: .milliseconds(40))

        #expect(granted)
        #expect(monitor.isAccessibilityGranted)
        #expect(!monitor.didRequestAccess)
        #expect(grantCount == 1)
    }

    @Test func requestPromptWhenAlreadyGrantedTriggersCallbackWithoutOpeningSettings() async {
        let state = MockState(trusted: false)
        var settingsOpenCount = 0
        var grantCount = 0

        let monitor = PermissionMonitor(
            trustChecker: { prompt in state.checkTrust(prompt: prompt) },
            settingsOpener: { settingsOpenCount += 1 },
            authPromptWindowCounter: { 0 },
            pollInterval: .milliseconds(20),
            promptFallbackDelay: .milliseconds(30)
        )

        monitor.startPollingUntilGranted {
            grantCount += 1
        }

        state.trusted = true
        monitor.requestPrompt()
        try? await Task.sleep(for: .milliseconds(60))

        #expect(monitor.isAccessibilityGranted)
        #expect(settingsOpenCount == 0)
        #expect(!monitor.didRequestAccess)
        #expect(grantCount == 1)
    }
}
