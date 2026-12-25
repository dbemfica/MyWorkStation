import SwiftUI

/// Configurações → Desenvolvimento.
struct DevelopmentSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat

    var body: some View {
        SettingsPage(title: "Desenvolvimento", subtitle: "Recursos para testar o app sem contas reais.", padding: padding) {
            SettingsGroup {
                SettingsToggle(title: "Mostrar conectores simulados",
                               detail: "Conectores simulados usam dados fictícios e são sempre identificados como Simulado.",
                               isOn: Binding(get: { model.preferences.showSimulatedConnectors },
                                             set: { v in model.updatePreferences { $0.showSimulatedConnectors = v }
                                                 Task { await model.reloadCatalog() } }))
            }
        }
    }
}
