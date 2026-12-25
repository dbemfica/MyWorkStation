import SwiftUI
import Application

/// Configurações → Aparência: fonte do texto do app, com prévia ao vivo, e elementos do compositor.
struct AppearanceSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    private var font: FontPreferences { model.preferences.font }

    private func binding<Value>(_ path: WritableKeyPath<FontPreferences, Value>) -> Binding<Value> {
        Binding(get: { font[keyPath: path] }, set: { value in model.updatePreferences { $0.font[keyPath: path] = value } })
    }

    var body: some View {
        SettingsPage(title: "Aparência", subtitle: "Fonte do app e elementos da conversa.", padding: padding) {
            VStack(alignment: .leading, spacing: Size.space2) {
                SettingsGroup(title: "Fonte") {
                    SettingsPicker(title: "Família da fonte", selection: binding(\.family)) {
                        ForEach(FontFamilyChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    SettingsPicker(title: "Tamanho do texto", selection: binding(\.sizeOffset)) {
                        ForEach(Array(FontPreferences.sizeOffsetRange), id: \.self) { offset in
                            // Relativo ao corpo do texto. Ex.: "14 pt (padrão)", "16 pt".
                            Text(FontPreferences.sizeTitle(offset: offset, base: Typo.body.size)).tag(offset)
                        }
                    }
                    SettingsPicker(title: "Espaçamento entre linhas", selection: binding(\.lineSpacing)) {
                        ForEach(LineSpacingChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text("Prévia: Revise o texto antes de enviar. A conversa e o compositor usam estas configurações.")
                        .type(Typo.body).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .settingsRowPadding()
                }
                HStack(alignment: .firstTextBaseline, spacing: Size.space3) {
                    SettingsNote(text: "Vale para o texto do app. Ícones e rótulos do sistema não mudam.")
                    Spacer(minLength: 0)
                    Button("Restaurar padrão") { model.updatePreferences { $0.font = FontPreferences() } }
                        .buttonStyle(WSButtonStyle(variant: .link))
                        .disabled(font == FontPreferences())
                }
            }
            SettingsGroup(title: "Compositor") {
                SettingsToggle(title: "Mostrar medidor de contexto no compositor",
                               detail: "Anel com os tokens ocupados na janela de contexto do modelo, quando o agente informa.",
                               isOn: Binding(get: { model.preferences.showContextMeter }, set: { v in model.updatePreferences { $0.showContextMeter = v } }))
            }
        }
    }
}
