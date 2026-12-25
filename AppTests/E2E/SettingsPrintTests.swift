import Foundation
import Testing

/// Gera imagens das Configurações para revisão visual. Só roda quando a pasta de saída é informada em
/// `TEST_RUNNER_MW_PRINTS`; na suíte normal fica desligado.
@MainActor
@Suite("Prints das Configurações", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct SettingsPrintTests {
    @Test(arguments: [720, 1240], [0, 4])
    func sections(width: Int, sizeOffset: Int) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        try await HeadlessApp.run(size: CGSize(width: width, height: 840)) { app in
            app.model.updatePreferences { $0.font.sizeOffset = sizeOffset }
            try await app.connect("Serviço simulado")
            @MainActor func shoot(_ name: String) async throws {
                for _ in 0..<10 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
                try app.snapshot(scale: 1).write(to: folder.appendingPathComponent("config-\(width)-\(sizeOffset)-\(name).png"))
            }
            for section in SettingsSection.allCases {
                app.model.settingsSection = section
                try await shoot(section.rawValue)
            }
            app.model.settingsSection = .connectors
            try await app.press("Detalhes de Serviço simulado")
            try await shoot("detalhes")
        }
    }
}
