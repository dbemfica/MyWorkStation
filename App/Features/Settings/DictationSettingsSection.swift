import SwiftUI
import Application

/// Configurações → Ditado: idioma falado e modelos de fala instalados no Mac.
struct DictationSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    @State private var availability: [String: SpeechAvailability] = [:]

    private func refresh() async {
        for option in DictationLanguages.options {
            availability[option.id] = await model.dictation.availability(localeID: option.id)
        }
    }

    @ViewBuilder private func modelStatus(_ id: String) -> some View {
        let installing: Double? = {
            if case .installingModel(let p) = model.dictation.phase, model.dictation.activeSession == nil { return p }
            return nil
        }()
        switch availability[id] {
        case nil: ProgressView().controlSize(.small)
        case .ready?: Pill(text: UIText(.settingsInstalled), symbol: "checkmark.circle", tone: .good)
        case .unsupported?: Pill(text: UIText(.settingsNoLocalSupport), symbol: "minus.circle")
        case .modelNotInstalled?:
            if let installing {
                ProgressView(value: installing).frame(width: 90)
                    .accessibilityLabel(UIText(.settingsDownloadingModelIntPercent(int: Int(installing * 100))))
            } else {
                Button(UIText(.settingsDownloadModel)) {
                    Task { await model.dictation.prepareModel(localeID: id); await refresh() }
                }
                .buttonStyle(WSButtonStyle(variant: .secondary))
                .help(UIText(.settingsTheInitialSetupUsesTheNetwork))
            }
        }
    }

    var body: some View {
        SettingsPage(title: UIText(.settingsDictation), subtitle: UIText(.settingsAudioIsTranscribedOnlyOnThis), padding: padding) {
            SettingsGroup {
                SettingsPicker(title: UIText(.settingsSpokenLanguage), detail: UIText(.settingsIndependentOfTheInterfaceLanguageApplies),
                               selection: Binding(get: { model.preferences.dictationLocale }, set: { v in model.updatePreferences { $0.dictationLocale = v } })) {
                    ForEach(DictationLanguages.options, id: \.id) { Text($0.name).tag($0.id) }
                }
            }
            VStack(alignment: .leading, spacing: Size.space2) {
                SettingsGroup(title: UIText(.settingsAppleSpeechModels)) {
                    ForEach(DictationLanguages.options, id: \.id) { option in
                        SettingsRow(title: UIText(option.name)) { modelStatus(option.id) }
                            .accessibilityElement(children: .contain)
                    }
                }
                Button(UIText(.settingsCheckAgain)) { Task { await refresh() } }
                    .buttonStyle(WSButtonStyle(variant: .link))
            }
        }
        .task { await refresh() }
    }
}
