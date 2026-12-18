import Foundation
import UserNotifications

@MainActor
protocol AutoLearnNotifying: AnyObject {
    var onUndoIgnore: (@MainActor (String) -> Void)? { get set }
    func notifyAutoLearned(word: String, replacement: String)
    func cancelNotification(forWord word: String)
}

@MainActor
final class NoOpAutoLearnNotifier: AutoLearnNotifying {
    var onUndoIgnore: (@MainActor (String) -> Void)?
    func notifyAutoLearned(word: String, replacement: String) {}
    func cancelNotification(forWord word: String) {}
}

@MainActor
final class AutoLearnNotifier: NSObject, AutoLearnNotifying, UNUserNotificationCenterDelegate {
    nonisolated private static let categoryIdentifier = "klip.autolearn.category"
    nonisolated private static let undoActionIdentifier = "klip.autolearn.undo"
    nonisolated private static let wordUserInfoKey = "word"

    var onUndoIgnore: (@MainActor (String) -> Void)?

    private let center: UNUserNotificationCenter?

    override init() {
        let canUseUserNotifications = Bundle.main.bundleURL.pathExtension == "app" && !AppModel.isRunningUnderTests
        self.center = canUseUserNotifications ? UNUserNotificationCenter.current() : nil
        super.init()
        if let center {
            center.delegate = self
            let undoAction = UNNotificationAction(
                identifier: Self.undoActionIdentifier,
                title: "Remove from Ignored",
                options: []
            )
            let category = UNNotificationCategory(
                identifier: Self.categoryIdentifier,
                actions: [undoAction],
                intentIdentifiers: [],
                options: []
            )
            center.setNotificationCategories([category])
        }
    }

    func notifyAutoLearned(word: String, replacement: String) {
        guard let center else { return }
        let identifier = Self.notificationIdentifier(forWord: word)

        Task { @MainActor in
            let settings = await center.notificationSettings()
            switch settings.authorizationStatus {
            case .notDetermined:
                let granted = (try? await center.requestAuthorization(options: [.alert])) ?? false
                guard granted else { return }
            case .authorized, .provisional:
                break
            default:
                return
            }

            let content = UNMutableNotificationContent()
            content.title = "Ignored \"\(word)\""
            content.body = "Klip will stop auto-fixing \"\(word)\" to \"\(replacement)\"."
            content.categoryIdentifier = Self.categoryIdentifier
            content.userInfo = [Self.wordUserInfoKey: word]

            let request = UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            try? await center.add(request)
        }
    }

    func cancelNotification(forWord word: String) {
        guard let center else { return }
        let identifier = Self.notificationIdentifier(forWord: word)
        center.removePendingNotificationRequests(withIdentifiers: [identifier])
        center.removeDeliveredNotifications(withIdentifiers: [identifier])
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .list]
    }

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        guard response.actionIdentifier == Self.undoActionIdentifier,
              let word = response.notification.request.content.userInfo[Self.wordUserInfoKey] as? String else {
            return
        }
        await MainActor.run { [weak self] in
            self?.onUndoIgnore?(word)
        }
    }

    nonisolated private static func notificationIdentifier(forWord word: String) -> String {
        let normalized = IgnoreList.normalize(word)
        let encoded = Data(normalized.utf8).base64EncodedString()
        return "klip.autolearn.\(encoded)"
    }
}
