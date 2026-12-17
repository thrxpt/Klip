import AppKit
import ApplicationServices
import CoreGraphics
import Darwin
import Foundation
import Observation
import Security

nonisolated struct AccessibilityPromptGuidance: Equatable, Sendable {
    let title: String
    let message: String
    let actionTitle: String
}

nonisolated enum AccessibilityAccessState: Equatable, Sendable {
    case granted
    case notGranted
    case awaitingSystemSettings
    case needsRegrantAfterUpdate(didOpenSettings: Bool)

    var guidance: AccessibilityPromptGuidance {
        switch self {
        case .granted, .notGranted:
            return AccessibilityPromptGuidance(
                title: "Accessibility Permission Needed",
                message: "Grant access so Klip can monitor keystrokes and replace wrong-layout text.",
                actionTitle: "Grant Access"
            )
        case .awaitingSystemSettings:
            return AccessibilityPromptGuidance(
                title: "Accessibility Permission Needed",
                message: "Turn on Klip in Privacy & Security → Accessibility. If Klip is already on, select it, click − to remove it, then click + to re-add.",
                actionTitle: "Grant Access"
            )
        case .needsRegrantAfterUpdate:
            return AccessibilityPromptGuidance(
                title: "Re-enable Accessibility After Update",
                message: "Klip was updated with a new signature, so macOS kept a stale entry. Select Klip in Privacy & Security → Accessibility, click − to remove it, then click + to re-add.",
                actionTitle: "Open Accessibility Settings"
            )
        }
    }
}

@MainActor
@Observable
final class PermissionMonitor {
    private static let lastGrantedIdentityKey = "klip.accessibility.lastGrantedCodeIdentity"

    private(set) var accessState: AccessibilityAccessState = .notGranted

    var isAccessibilityGranted: Bool {
        accessState == .granted
    }

    var didRequestAccess: Bool {
        switch accessState {
        case .awaitingSystemSettings, .needsRegrantAfterUpdate(didOpenSettings: true):
            return true
        case .granted, .notGranted, .needsRegrantAfterUpdate(didOpenSettings: false):
            return false
        }
    }

    var needsRegrantAfterUpdate: Bool {
        if case .needsRegrantAfterUpdate = accessState {
            return true
        }
        return false
    }

    private let trustChecker: @Sendable (Bool) -> Bool
    private let settingsOpener: @MainActor () -> Void
    private let authPromptWindowCounter: @MainActor () -> Int
    private let defaults: UserDefaults?
    private let currentCodeIdentity: String?
    private var lastGrantedCodeIdentity: String?
    private let pollInterval: Duration
    private let promptFallbackDelay: Duration

    private var pollTask: Task<Void, Never>?
    private var promptFallbackTask: Task<Void, Never>?
    private var notificationRefreshTask: Task<Void, Never>?
    private var onGrantHandler: (@MainActor () -> Void)?
    private var onChangeHandler: (@MainActor (Bool) -> Void)?
    private var relay: AccessibilityNotificationRelay?

    private nonisolated static let allApplicationsTargetOption: (key: String, value: String)? = {
        let handle = UnsafeMutableRawPointer(bitPattern: -2) // RTLD_DEFAULT
        guard let keySym = dlsym(handle, "kAXTrustedCheckOptionTargetBundleIdentifier"),
              let valSym = dlsym(handle, "kAXTrustedCheckTargetAllApplications"),
              let keyCF = keySym.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee?.takeUnretainedValue(),
              let valCF = valSym.assumingMemoryBound(to: Unmanaged<CFString>?.self).pointee?.takeUnretainedValue() else {
            return nil
        }
        return (keyCF as String, valCF as String)
    }()

    private static let accessibilitySettingsURLs: [URL] = [
        "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
        "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
    ].compactMap(URL.init(string:))

    init(
        trustChecker: @escaping @Sendable (_ prompt: Bool) -> Bool = PermissionMonitor.checkAccessibilityTrusted,
        settingsOpener: @escaping @MainActor () -> Void = PermissionMonitor.openAccessibilitySettings,
        authPromptWindowCounter: @escaping @MainActor () -> Int = PermissionMonitor.visibleAuthPromptWindowCount,
        defaults: UserDefaults? = nil,
        codeIdentityProvider: @escaping @Sendable () -> String? = PermissionMonitor.currentCodeIdentity,
        pollInterval: Duration = .milliseconds(750),
        promptFallbackDelay: Duration = .milliseconds(300)
    ) {
        self.trustChecker = trustChecker
        self.settingsOpener = settingsOpener
        self.authPromptWindowCounter = authPromptWindowCounter
        self.defaults = defaults
        if let defaults {
            self.currentCodeIdentity = codeIdentityProvider()
            self.lastGrantedCodeIdentity = defaults.string(forKey: Self.lastGrantedIdentityKey)
        } else {
            self.currentCodeIdentity = nil
            self.lastGrantedCodeIdentity = nil
        }
        self.pollInterval = pollInterval
        self.promptFallbackDelay = promptFallbackDelay
        refresh()
    }

    private nonisolated static let cachedProcessCodeIdentity: String? = computeCurrentCodeIdentity()

    nonisolated static func currentCodeIdentity() -> String? {
        cachedProcessCodeIdentity
    }

    private nonisolated static func computeCurrentCodeIdentity() -> String? {
        var selfCode: SecCode?
        guard SecCodeCopySelf([], &selfCode) == errSecSuccess, let selfCode else {
            return nil
        }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(selfCode, [], &staticCode) == errSecSuccess,
              let staticCode else {
            return nil
        }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess,
              let requirement else {
            return nil
        }
        var requirementString: CFString?
        guard SecRequirementCopyString(requirement, [], &requirementString) == errSecSuccess,
              let requirementString else {
            return nil
        }
        return requirementString as String
    }

    nonisolated static func checkAccessibilityTrusted(prompt: Bool = false) -> Bool {
        var options: [CFString: Any] = [:]
        if prompt {
            options[kAXTrustedCheckOptionPrompt.takeUnretainedValue()] = true
        }
        if let target = allApplicationsTargetOption {
            options[target.key as CFString] = target.value as CFString
        }
        if options.isEmpty {
            return AXIsProcessTrusted()
        }
        return AXIsProcessTrustedWithOptions(options as CFDictionary)
    }

    func refresh() {
        applyTrustState(trustChecker(false))
    }

    func observeChanges(_ handler: @escaping @MainActor (Bool) -> Void) {
        onChangeHandler = handler
        relay = AccessibilityNotificationRelay { [weak self] in
            guard let self else { return }
            self.notificationRefreshTask?.cancel()
            self.notificationRefreshTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(150))
                guard !Task.isCancelled, let self else { return }
                self.refresh()
            }
        }
    }

    func requestPrompt() {
        if needsRegrantAfterUpdate {
            openSystemSettings()
            return
        }

        let beforePromptWindows = authPromptWindowCounter()
        let granted = trustChecker(true)
        applyTrustState(granted)
        guard !isAccessibilityGranted else { return }

        accessState = .awaitingSystemSettings
        startPollingUntilGranted()

        promptFallbackTask?.cancel()
        promptFallbackTask = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: self.promptFallbackDelay)
            guard !Task.isCancelled, !self.isAccessibilityGranted else { return }
            self.refresh()
            guard !self.isAccessibilityGranted else { return }
            if self.authPromptWindowCounter() <= beforePromptWindows {
                self.settingsOpener()
            }
        }
    }

    func openSystemSettings() {
        refresh()
        guard !isAccessibilityGranted else { return }
        accessState = needsRegrantAfterUpdate
            ? .needsRegrantAfterUpdate(didOpenSettings: true)
            : .awaitingSystemSettings
        promptFallbackTask?.cancel()
        promptFallbackTask = nil
        settingsOpener()
        startPollingUntilGranted()
    }

    func startPollingUntilGranted(onGrant: (@MainActor () -> Void)? = nil) {
        if let onGrant {
            onGrantHandler = onGrant
        }
        let wasGranted = isAccessibilityGranted
        refresh()
        if isAccessibilityGranted {
            if wasGranted, let onGrant {
                onGrant()
            }
            return
        }
        guard pollTask == nil else { return }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                try? await Task.sleep(for: self.pollInterval)
                guard !Task.isCancelled else { return }
                self.refresh()
                if self.isAccessibilityGranted {
                    return
                }
            }
        }
    }

    private func applyTrustState(_ granted: Bool) {
        let previous = isAccessibilityGranted
        if granted {
            accessState = .granted
            if let current = currentCodeIdentity {
                lastGrantedCodeIdentity = current
                defaults?.set(current, forKey: Self.lastGrantedIdentityKey)
            }
            pollTask?.cancel()
            pollTask = nil
            promptFallbackTask?.cancel()
            promptFallbackTask = nil
        } else {
            let hasSignatureMismatch = lastGrantedCodeIdentity != nil
                && currentCodeIdentity != nil
                && lastGrantedCodeIdentity != currentCodeIdentity
            if hasSignatureMismatch {
                let previouslyOpened = (accessState == .needsRegrantAfterUpdate(didOpenSettings: true))
                accessState = .needsRegrantAfterUpdate(didOpenSettings: previouslyOpened)
            } else if accessState == .awaitingSystemSettings {
                accessState = .awaitingSystemSettings
            } else {
                accessState = .notGranted
            }
        }
        if granted != previous {
            onChangeHandler?(granted)
        }
        if granted && !previous {
            onGrantHandler?()
        }
    }

    private static func openAccessibilitySettings() {
        openSettingsURL(at: 0)
    }

    private static func openSettingsURL(at index: Int) {
        guard index < accessibilitySettingsURLs.count else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = true
        NSWorkspace.shared.open(accessibilitySettingsURLs[index], configuration: config) { _, error in
            guard error != nil else { return }
            Task { @MainActor in
                Self.openSettingsURL(at: index + 1)
            }
        }
    }

    private static func visibleAuthPromptWindowCount() -> Int {
        let promptPIDs = Set(
            NSRunningApplication
                .runningApplications(withBundleIdentifier: "com.apple.accessibility.universalAccessAuthWarn")
                .map(\.processIdentifier)
        )
        guard !promptPIDs.isEmpty else { return 0 }
        guard let infoList = CGWindowListCopyWindowInfo(
            [.optionOnScreenOnly, .excludeDesktopElements],
            kCGNullWindowID
        ) as? [[String: Any]] else {
            return 0
        }
        var count = 0
        for info in infoList {
            guard let ownerPID = (info[kCGWindowOwnerPID as String] as? NSNumber)?.int32Value,
                  promptPIDs.contains(ownerPID) else {
                continue
            }
            let alpha = (info[kCGWindowAlpha as String] as? Double) ?? 1.0
            guard alpha > 0 else { continue }
            if let boundsDict = info[kCGWindowBounds as String] as? NSDictionary,
               let rect = CGRect(dictionaryRepresentation: boundsDict as CFDictionary),
               rect.width > 1, rect.height > 1 {
                count += 1
            }
        }
        return count
    }
}

nonisolated private final class AccessibilityNotificationRelay: NSObject, @unchecked Sendable {
    private let handler: @MainActor @Sendable () -> Void

    init(handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
        super.init()
        DistributedNotificationCenter.default().addObserver(
            self,
            selector: #selector(handleNotification(_:)),
            name: Notification.Name("com.apple.accessibility.api"),
            object: nil,
            suspensionBehavior: .deliverImmediately
        )
    }

    deinit {
        DistributedNotificationCenter.default().removeObserver(self)
    }

    @objc private func handleNotification(_ notification: Notification) {
        let callback = handler
        Task { @MainActor in
            callback()
        }
    }
}
