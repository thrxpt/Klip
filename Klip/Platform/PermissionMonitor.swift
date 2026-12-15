import AppKit
import ApplicationServices
import Foundation
import Observation

@MainActor
@Observable
final class PermissionMonitor {
    private(set) var isAccessibilityGranted: Bool = false
    private var pollTask: Task<Void, Never>?

    init() {
        refresh()
    }

    func refresh() {
        isAccessibilityGranted = AXIsProcessTrusted()
    }

    func requestPrompt() {
        let key = "AXTrustedCheckOptionPrompt" as CFString
        let options = [key: true] as CFDictionary
        isAccessibilityGranted = AXIsProcessTrustedWithOptions(options)
        startPollingUntilGranted()
    }

    func openSystemSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else {
            return
        }
        NSWorkspace.shared.open(url)
        startPollingUntilGranted()
    }

    func startPollingUntilGranted(onGrant: (@MainActor () -> Void)? = nil) {
        refresh()
        guard !isAccessibilityGranted else {
            onGrant?()
            return
        }
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(1))
                guard let self else { return }
                self.refresh()
                if self.isAccessibilityGranted {
                    onGrant?()
                    return
                }
            }
        }
    }
}
