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
        SettingsPage(title: UIText(.settingsAppearance), subtitle: UIText(.settingsAppFontAndConversationElements), padding: padding) {
            VStack(alignment: .leading, spacing: Size.space2) {
                SettingsGroup(title: UIText(.settingsFont)) {
                    SettingsPicker(title: UIText(.settingsFontFamily), selection: binding(\.family)) {
                        ForEach(FontFamilyChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    SettingsPicker(title: UIText(.settingsTextSize), selection: binding(\.sizeOffset)) {
                        ForEach(Array(FontPreferences.sizeOffsetRange), id: \.self) { offset in
                            // Relativo ao corpo do texto. Ex.: "14 pt (padrão)", "16 pt".
                            Text(FontPreferences.sizeTitle(offset: offset, base: Typo.body.size)).tag(offset)
                        }
                    }
                    SettingsPicker(title: UIText(.settingsLineSpacing), selection: binding(\.lineSpacing)) {
                        ForEach(LineSpacingChoice.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    Text(UIText(.settingsPreviewReviewTheTextBeforeSending))
                        .type(Typo.body).foregroundStyle(Palette.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .settingsRowPadding()
                }
                HStack(alignment: .firstTextBaseline, spacing: Size.space3) {
                    SettingsNote(text: UIText(.settingsAppliesToTheAppsTextIcons))
                    Spacer(minLength: 0)
                    Button(UIText(.settingsRestoreDefault)) { model.updatePreferences { $0.font = FontPreferences() } }
                        .buttonStyle(WSButtonStyle(variant: .link))
                        .disabled(font == FontPreferences())
                }
            }
            SettingsGroup(title: UIText(.settingsComposer)) {
                SettingsToggle(title: UIText(.settingsShowContextMeterInTheComposer),
                               detail: UIText(.settingsARingWithTheTokensUsed),
                               isOn: Binding(get: { model.preferences.showContextMeter }, set: { v in model.updatePreferences { $0.showContextMeter = v } }))
            }
        }
    }
}
