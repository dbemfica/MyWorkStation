import AppKit
import Foundation
import UserNotifications
import Domain
import Application

/// Notificações do sistema para sessões em segundo plano, com a ação de abrir a sessão.
@MainActor
final class SessionNotifier: NSObject, UNUserNotificationCenterDelegate {
    nonisolated static let category = "session"
    nonisolated static let openAction = "open"

    private let onOpen: @MainActor (SessionID) -> Void
    private var authorized: Bool?

    init(onOpen: @escaping @MainActor (SessionID) -> Void) {
        self.onOpen = onOpen
        super.init()
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: [UNNotificationAction(identifier: Self.openAction, title: "Abrir", options: [.foreground])],
            intentIdentifiers: [])])
    }

    /// Mostra o aviso; a permissão só é pedida no primeiro aviso, quando o recurso é usado.
    func post(_ notice: SessionNotice) {
        Task {
            let center = UNUserNotificationCenter.current()
            if authorized == nil {
                authorized = (try? await center.requestAuthorization(options: [.alert, .sound])) ?? false
            }
            guard authorized == true else { return }
            let content = UNMutableNotificationContent()
            content.title = notice.title
            content.body = notice.body
            content.categoryIdentifier = Self.category
            content.userInfo = ["session": notice.sessionID.rawValue.uuidString]
            if notice.kind != .completed { content.sound = .default }
            try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
        }
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard response.actionIdentifier == Self.openAction || response.actionIdentifier == UNNotificationDefaultActionIdentifier,
              let raw = response.notification.request.content.userInfo["session"] as? String, let uuid = UUID(uuidString: raw) else { return }
        await MainActor.run {
            NSApp.activate()
            onOpen(SessionID(uuid))
        }
    }
}
