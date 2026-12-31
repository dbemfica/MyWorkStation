import SwiftUI
import Domain
import Application

/// Configurações → Aplicativo: versão instalada e atualização a pedido.
struct ApplicationSettingsSection: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let padding: CGFloat

    var body: some View {
        SettingsPage(title: UIText(.settingsApplication), subtitle: UIText(.settingsLanguageInstalledVersionAndUpdates), padding: padding) {
            SettingsGroup { InterfaceLanguageRow() }
            SettingsGroup {
                SettingsRow(title: .verbatim("My Workstation")) {
                    Text(UIText(.settingsVersionAppVersion(appVersion: model.composition.appVersion))).type(Typo.body).foregroundStyle(Palette.textSecondary)
                }
                SettingsRow(title: UIText(.settingsReleaseNotes)) {
                    Button(UIText(.settingsViewOnGitHub)) { openURL(AppModel.releasesPage) }
                        .buttonStyle(WSButtonStyle(variant: .link))
                }
            }
            SettingsGroup(title: UIText(.settingsUpdates),
                          note: UIText(.settingsTheAppOnlyChecksForUpdates)) {
                AppUpdateRow()
            }
        }
    }
}

/// Escolha do idioma. Vale na hora; em Automático, a linha abaixo diz qual está em uso.
private struct InterfaceLanguageRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let choice = model.preferences.interfaceLanguage
        VStack(alignment: .leading, spacing: 0) {
            SettingsPicker(title: UIText(.settingsInterfaceLanguage), detail: UIText(.settingsInterfaceLanguageHelp),
                           selection: Binding(get: { choice }, set: { model.setInterfaceLanguage($0) })) {
                ForEach(InterfaceLanguage.allCases, id: \.self) { Text($0.label).tag($0) }
            }
            .accessibilityIdentifier("settings.interface-language")
            if choice == .system {
                SettingsNote(text: UIText { [name = model.language.effective.name] _ in .settingsLanguageInUse(language: name) })
                    .settingsRowPadding()
            }
        }
    }
}

private struct AppUpdateRow: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let state = model.updates.state
        HStack(spacing: Size.space4) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(state.title).type(Typo.body).foregroundStyle(Palette.text)
                if let detail = state.detail {
                    Text(detail).type(Typo.caption).foregroundStyle(isFailure(state) ? Palette.error : Palette.textSecondary)
                }
                if state.action == .install, let warning = model.restartWarning {
                    Text(warning).type(Typo.caption).foregroundStyle(Palette.warning)
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            control(state)
        }
        .settingsRowPadding()
        .frame(minHeight: Size.sessionRowHeight)
    }

    private func isFailure(_ state: AppUpdateState) -> Bool {
        if case .failed = state { true } else { false }
    }

    @ViewBuilder private func control(_ state: AppUpdateState) -> some View {
        if let action = state.action, let title = state.actionTitle {
            Button(UIText(title)) {
                switch action {
                case .check: model.updates.check()
                case .install: model.updates.install()
                }
            }
            .buttonStyle(WSButtonStyle(variant: action == .install ? .primary : .secondary))
        } else if case .downloading(_, let percent?) = state {
            ProgressView(value: Double(percent), total: 100).frame(width: 110).tint(Palette.accent)
                .accessibilityLabel(state.title)
        } else {
            ProgressView().controlSize(.small).accessibilityLabel(state.title)
        }
    }
}
