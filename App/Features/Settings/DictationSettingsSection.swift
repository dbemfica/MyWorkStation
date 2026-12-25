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
        case .ready?: Pill(text: "Instalado", symbol: "checkmark.circle", tone: .good)
        case .unsupported?: Pill(text: "Sem suporte local", symbol: "minus.circle")
        case .modelNotInstalled?:
            if let installing {
                ProgressView(value: installing).frame(width: 90)
                    .accessibilityLabel("Baixando modelo, \(Int(installing * 100)) por cento")
            } else {
                Button("Baixar modelo") {
                    Task { await model.dictation.prepareModel(localeID: id); await refresh() }
                }
                .buttonStyle(WSButtonStyle(variant: .secondary))
                .help("A preparação inicial usa a rede pelo mecanismo da Apple. Depois funciona offline.")
            }
        }
    }

    var body: some View {
        SettingsPage(title: "Ditado", subtitle: "O áudio é transcrito somente neste Mac.", padding: padding) {
            SettingsGroup {
                SettingsPicker(title: "Idioma falado", detail: "Independe do idioma da interface. Vale a partir da próxima gravação.",
                               selection: Binding(get: { model.preferences.dictationLocale }, set: { v in model.updatePreferences { $0.dictationLocale = v } })) {
                    ForEach(DictationLanguages.options, id: \.id) { Text($0.name).tag($0.id) }
                }
            }
            VStack(alignment: .leading, spacing: Size.space2) {
                SettingsGroup(title: "Modelos de fala da Apple") {
                    ForEach(DictationLanguages.options, id: \.id) { option in
                        SettingsRow(title: option.name) { modelStatus(option.id) }
                            .accessibilityElement(children: .contain)
                    }
                }
                Button("Verificar novamente") { Task { await refresh() } }
                    .buttonStyle(WSButtonStyle(variant: .link))
            }
        }
        .task { await refresh() }
    }
}
