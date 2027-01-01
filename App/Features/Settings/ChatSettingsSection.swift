import SwiftUI
import Domain
import Application

/// Configurações → Chat: o que a conversa mostra e como o envio funciona.
struct ChatSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    var body: some View {
        SettingsPage(title: UIText(.settingsChat), subtitle: UIText(.settingsHowTheConversationSendingAndPermissions), padding: padding) {
            SettingsGroup(title: UIText(.commonConversation)) {
                SettingsToggle(title: UIText(.settingsHideToolCalls),
                               detail: UIText(.settingsHidesCommandsFileChangesAndTools),
                               isOn: Binding(get: { model.preferences.hideToolCalls }, set: { v in model.updatePreferences { $0.hideToolCalls = v } }))
                    .accessibilityIdentifier("hide-tool-calls")
                SettingsToggle(title: UIText(.settingsSuggestTheNextPrompt),
                               detail: UIText(.settingsAtTheEndOfATurn),
                               isOn: Binding(get: { model.preferences.promptSuggestions }, set: { v in model.updatePreferences { $0.promptSuggestions = v } }))
                    .accessibilityIdentifier("prompt-suggestions")
            }
            SettingsGroup(title: UIText(.settingsSending)) {
                SettingsPicker(title: UIText(.settingsSendWhileTheAgentIsWorking),
                               detail: UIText(.settingsEnterDoesTheOppositeActionAgents),
                               selection: Binding(get: { model.preferences.sendWhileRunning }, set: { v in model.updatePreferences { $0.sendWhileRunning = v } })) {
                    ForEach(SendWhileRunning.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            SettingsGroup(title: UIText(.settingsPermissionModeForNewSessions),
                          note: UIText(.settingsIfTheAgentDoesntOfferThe)) {
                // Todas as opções à vista: a explicação de cada modo pesa na escolha.
                Picker(UIText(.settingsPermissionModeForNewSessions), selection: Binding(get: { model.preferences.defaultPermissionMode }, set: { v in model.updatePreferences { $0.defaultPermissionMode = v } })) {
                    ForEach(PermissionMode.allCases, id: \.self) { mode in
                        Text(UIText.joined([UIText(mode.label), UIText(mode.detail)], separator: " — ")).tag(mode)
                    }
                }
                .clickableCursor()
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .accessibilityLabel(UIText(.settingsPermissionModeForNewSessions))
                .settingsRowPadding()
            }
        }
    }
}
