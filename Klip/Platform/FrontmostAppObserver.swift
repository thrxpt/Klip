import AppKit
import Foundation
import Observation

@MainActor
@Observable
final class FrontmostAppObserver {
    private(set) var current: AppIdentity?
    private var observer: NSObjectProtocol?

    init() {
        refresh()
    }

    func refresh() {
        current = NSWorkspace.shared.frontmostApplication.map(Self.identity(from:))
    }

    func observeChanges(_ onChange: @escaping @MainActor (AppIdentity?) -> Void) {
        if let observer {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
        observer = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self else { return }
                self.current = app.map(Self.identity(from:))
                onChange(self.current)
            }
        }
    }

    func runningUserApps() -> [AppIdentity] {
        NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> AppIdentity? in
                guard let bundleID = app.bundleIdentifier else { return nil }
                return AppIdentity(
                    pid: app.processIdentifier,
                    bundleID: bundleID,
                    name: app.localizedName ?? bundleID
                )
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private static func identity(from app: NSRunningApplication) -> AppIdentity {
        AppIdentity(
            pid: app.processIdentifier,
            bundleID: app.bundleIdentifier,
            name: app.localizedName ?? app.bundleIdentifier ?? "App"
        )
    }
}
