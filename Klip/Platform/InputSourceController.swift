import Carbon
import Foundation
import Observation

@MainActor
@Observable
final class InputSourceController {
    private(set) var currentLayout: LayoutID?
    private(set) var availableLayouts: Set<LayoutID> = []
    private var notificationObserver: NSObjectProtocol?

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
            if let source = findInputSource(id: sourceID) {
                let status = TISSelectInputSource(source)
                if status == noErr {
                    currentLayout = layout
                    return true
                }
            }
        }
        return false
    }

    func observeChanges(_ handler: @escaping @MainActor (LayoutID?) -> Void) {
        if let existing = notificationObserver {
            DistributedNotificationCenter.default().removeObserver(existing)
        }
        let name = NSNotification.Name(rawValue: kTISNotifySelectedKeyboardInputSourceChanged as String)
        notificationObserver = DistributedNotificationCenter.default().addObserver(
            forName: name,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refresh()
                handler(self.currentLayout)
            }
        }
    }

    func isInstalled(_ layout: LayoutID) -> Bool {
        availableLayouts.contains(layout)
    }

    private func readCurrentLayout() -> LayoutID? {
        let current = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let sourceID = inputSourceID(of: current) else { return nil }
        return LayoutID.allCases.first { $0.tisSourceIDs.contains(sourceID) }
    }

    private func discoverEnabledLayouts() -> Set<LayoutID> {
        guard let list = TISCreateInputSourceList(nil, false)?.takeRetainedValue() as? [TISInputSource] else {
            return []
        }
        var found: Set<LayoutID> = []
        for source in list {
            guard isSelectCapableKeyboard(source),
                  let sourceID = inputSourceID(of: source) else {
                continue
            }
            if let layout = LayoutID.allCases.first(where: { $0.tisSourceIDs.contains(sourceID) }) {
                found.insert(layout)
            }
        }
        return found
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

    private func isSelectCapableKeyboard(_ source: TISInputSource) -> Bool {
        guard let catPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceCategory) else { return false }
        let category = Unmanaged<CFString>.fromOpaque(catPtr).takeUnretainedValue() as String
        guard category == (kTISCategoryKeyboardInputSource as String) else { return false }
        guard let selPtr = TISGetInputSourceProperty(source, kTISPropertyInputSourceIsSelectCapable) else { return false }
        return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(selPtr).takeUnretainedValue())
    }
}
