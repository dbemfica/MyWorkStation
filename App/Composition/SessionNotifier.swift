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
    private let text: @MainActor (UIText) -> String
    private var authorized: Bool?

    init(text: @escaping @MainActor (UIText) -> String, onOpen: @escaping @MainActor (SessionID) -> Void) {
        self.text = text
        self.onOpen = onOpen
        super.init()
        UNUserNotificationCenter.current().delegate = self
        registerCategory()
    }

    /// O sistema lê o título da ação da categoria registrada, então ela é refeita a cada aviso, no idioma da hora.
    private func registerCategory() {
        UNUserNotificationCenter.current().setNotificationCategories([UNNotificationCategory(
            identifier: Self.category,
            actions: [UNNotificationAction(identifier: Self.openAction, title: text(UIText(.notificationOpen)), options: [.foreground])],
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
            registerCategory()
            content.title = text(UIText(notice.titleText))
            content.body = text(UIText(notice.bodyText))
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
