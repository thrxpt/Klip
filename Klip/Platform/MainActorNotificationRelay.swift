import Foundation

nonisolated final class MainActorNotificationRelay: NSObject, @unchecked Sendable {
    private let center: NotificationCenter
    private let handler: @MainActor @Sendable () -> Void

    init(
        center: NotificationCenter = .default,
        names: [Notification.Name],
        handler: @escaping @MainActor @Sendable () -> Void
    ) {
        self.center = center
        self.handler = handler
        super.init()
        for name in names {
            center.addObserver(
                self,
                selector: #selector(handleNotification(_:)),
                name: name,
                object: nil
            )
        }
    }

    init(
        distributedNames names: [Notification.Name],
        suspensionBehavior: DistributedNotificationCenter.SuspensionBehavior = .deliverImmediately,
        handler: @escaping @MainActor @Sendable () -> Void
    ) {
        let distributedCenter = DistributedNotificationCenter.default()
        self.center = distributedCenter
        self.handler = handler
        super.init()
        for name in names {
            distributedCenter.addObserver(
                self,
                selector: #selector(handleNotification(_:)),
                name: name,
                object: nil,
                suspensionBehavior: suspensionBehavior
            )
        }
    }

    deinit {
        center.removeObserver(self)
    }

    @objc private func handleNotification(_ notification: Notification) {
        let callback = handler
        Task { @MainActor in
            callback()
        }
    }
}
