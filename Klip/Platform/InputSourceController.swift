import Carbon
import Foundation
import Observation

@MainActor
@Observable
final class InputSourceController {
    private(set) var currentLayout: LayoutID?
    private(set) var availableLayouts: Set<LayoutID> = []
    private var relay: NotificationRelay?
    private var verifySelectTask: Task<Void, Never>?

    init() {
        refresh()
    }

    func refresh() {
        availableLayouts = discoverEnabledLayouts()
        currentLayout = readCurrentLayout()
    }

    @discardableResult
    func select(_ layout: LayoutID) -> Bool {
        for sourceID in layout.tisSourceIDs {
            if let source = findInputSource(id: sourceID),
               selectSource(source, as: layout) {
                return true
            }
        }
        if layout == .latinQWERTY {
            let fallback = TISCopyCurrentASCIICapableKeyboardInputSource().takeRetainedValue()
            if selectSource(fallback, as: layout) {
                return true
            }
        }
        return false
    }

    func syncObserved(_ layout: LayoutID) {
        guard currentLayout != layout else { return }
        currentLayout = layout
    }

    func observeChanges(_ handler: @escaping @MainActor @Sendable (LayoutID?) -> Void) {
        relay = NotificationRelay { [weak self] in
            guard let self else { return }
            self.refresh()
            handler(self.currentLayout)
        }
    }

    func isInstalled(_ layout: LayoutID) -> Bool {
        availableLayouts.contains(layout)
    }

    private func selectSource(_ source: TISInputSource, as layout: LayoutID) -> Bool {
        guard TISSelectInputSource(source) == noErr else { return false }
        currentLayout = layout
        verifySelectTask?.cancel()
        verifySelectTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(80))
            guard !Task.isCancelled, let self else { return }
            self.refresh()
        }
        return true
    }

    private func readCurrentLayout() -> LayoutID? {
        let layoutSource = TISCopyCurrentKeyboardLayoutInputSource().takeRetainedValue()
        if let matched = matchLayout(from: layoutSource) {
            return matched
        }
        let currentSource = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        return matchLayout(from: currentSource)
    }

    private func discoverEnabledLayouts() -> Set<LayoutID> {
        guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        var found: Set<LayoutID> = []
        for source in list {
            guard isSelectCapableKeyboard(source),
                  let layout = matchLayout(from: source) else {
                continue
            }
            found.insert(layout)
        }
        return found
    }

    private func matchLayout(from source: TISInputSource) -> LayoutID? {
        if let sourceID = inputSourceID(of: source),
           let exact = LayoutID.allCases.first(where: { $0.tisSourceIDs.contains(sourceID) }) {
            return exact
        }
        // Treat English-first ASCII-capable layouts (e.g. British, Australian, U.S. International)
        // as latinQWERTY while keeping Thai (whose secondary languages include "en") distinct.
        guard isASCIICapable(source),
              let primaryLanguage = inputSourceLanguages(of: source).first,
              primaryLanguage == "en" || primaryLanguage.hasPrefix("en_") || primaryLanguage.hasPrefix("en-") else {
            return nil
        }
        return .latinQWERTY
    }

    private func findInputSource(id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, false)?.takeRetainedValue() as? [TISInputSource] else {
            return nil
        }
        return list.first(where: isSelectCapableKeyboard)
    }

    private func inputSourceID(of source: TISInputSource) -> String? {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceID) else { return nil }
        return Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String
    }

    private func isASCIICapable(_ source: TISInputSource) -> Bool {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsASCIICapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(ptr).takeUnretainedValue())
    }

    private func inputSourceLanguages(of source: TISInputSource) -> [String] {
        guard let ptr = TISGetInputSourceProperty(source, kTISPropertyInputSourceLanguages) else { return [] }
        return Unmanaged<CFArray>.fromOpaque(ptr).takeUnretainedValue() as? [String] ?? []
    }

    private func isSelectCapableKeyboard(_ source: TISInputSource) -> Bool {
        guard let catPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceCategory) else { return false }
        let category = Unmanaged<CFString>.fromOpaque(catPtr).takeUnretainedValue() as String
        guard category == (kTISCategoryKeyboardInputSource as String) else { return false }
        guard let selPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(selPtr).takeUnretainedValue())
    }
}

nonisolated private final class NotificationRelay: NSObject, @unchecked Sendable {
    private let handler: @MainActor @Sendable () -> Void

    init(handler: @escaping @MainActor @Sendable () -> Void) {
        self.handler = handler
        super.init()
        let center = DistributedNotificationCenter.default()
        let names: [CFString] = [
            kTISNotifySelectedKeyboardInputSourceChanged,
            kTISNotifyEnabledKeyboardInputSourcesChanged,
        ]
        for cfName in names {
            center.addObserver(
                self,
                selector: #selector(handleNotification(_:)),
                name: Notification.Name(rawValue: cfName as String),
                object: nil,
                suspensionBehavior: .deliverImmediately
            )
        }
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
