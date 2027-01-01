import SwiftUI

/// Configurações → Desenvolvimento.
struct DevelopmentSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    var body: some View {
        SettingsPage(title: UIText(.settingsDevelopment), subtitle: UIText(.settingsFeaturesToTestTheAppWithout), padding: padding) {
            SettingsGroup {
                SettingsToggle(title: UIText(.settingsShowSimulatedConnectors),
                               detail: UIText(.settingsSimulatedConnectorsUseFictionalDataAnd),
                               isOn: Binding(get: { model.preferences.showSimulatedConnectors },
                                             set: { v in model.updatePreferences { $0.showSimulatedConnectors = v }
                                                 Task { await model.reloadCatalog() } }))
            }
        }
    }
}
