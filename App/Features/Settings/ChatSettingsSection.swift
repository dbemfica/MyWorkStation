import SwiftUI
import Domain
import Application

/// Configurações → Chat: o que a conversa mostra e como o envio funciona.
struct ChatSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    var body: some View {
        SettingsPage(title: "Chat", subtitle: "Como a conversa, o envio e as permissões funcionam.", padding: padding) {
            SettingsGroup(title: "Conversa") {
                SettingsToggle(title: "Ocultar chamadas de ferramenta",
                               detail: "Esconde comandos, alterações de arquivos e ferramentas entre as mensagens. A atividade continua registrada na sessão.",
                               isOn: Binding(get: { model.preferences.hideToolCalls }, set: { v in model.updatePreferences { $0.hideToolCalls = v } }))
                    .accessibilityIdentifier("hide-tool-calls")
                SettingsToggle(title: "Sugerir o próximo prompt",
                               detail: "Ao fim do turno, o compositor vazio mostra o próximo prompt previsto pelo agente; Tab usa. Só nos agentes que oferecem a previsão (Claude Code).",
                               isOn: Binding(get: { model.preferences.promptSuggestions }, set: { v in model.updatePreferences { $0.promptSuggestions = v } }))
                    .accessibilityIdentifier("prompt-suggestions")
            }
            SettingsGroup(title: "Envio") {
                SettingsPicker(title: "Enviar com o agente trabalhando",
                               detail: "⌘ + Enter faz a ação oposta. Agentes que não aceitam orientação sempre usam a fila.",
                               selection: Binding(get: { model.preferences.sendWhileRunning }, set: { v in model.updatePreferences { $0.sendWhileRunning = v } })) {
                    ForEach(SendWhileRunning.allCases, id: \.self) { Text($0.label).tag($0) }
                }
            }
            SettingsGroup(title: "Modo de permissão das sessões novas",
                          note: "Se o agente não oferecer o modo, o turno usa Supervisionado e avisa na conversa. ⌘ + Shift + A troca o modo da sessão.") {
                // Todas as opções à vista: a explicação de cada modo pesa na escolha.
                Picker("Modo de permissão das sessões novas", selection: Binding(get: { model.preferences.defaultPermissionMode }, set: { v in model.updatePreferences { $0.defaultPermissionMode = v } })) {
                    ForEach(PermissionMode.allCases, id: \.self) { mode in
                        Text("\(mode.label) — \(mode.detail)").tag(mode)
                    }
                }
                .clickableCursor()
                .pickerStyle(.radioGroup)
                .labelsHidden()
                .accessibilityLabel("Modo de permissão das sessões novas")
                .settingsRowPadding()
            }
        }
    }
}
