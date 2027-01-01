import Foundation
import Testing
import Application

/// Gera imagens das telas principais nos dois idiomas para revisão visual. Só roda quando a pasta de saída é
/// informada em `TEST_RUNNER_MW_PRINTS`; na suíte normal fica desligado.
@MainActor
@Suite("Prints do idioma", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct InterfaceLanguagePrintTests {
    @Test(arguments: [InterfaceLanguage.portuguese, .english], [0, 4])
    func screens(language: InterfaceLanguage, sizeOffset: Int) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        try await HeadlessApp.run(size: CGSize(width: 720, height: 840), simulatedAzure: true, language: language) { app in
            app.model.updatePreferences { $0.font.sizeOffset = sizeOffset }
            for connector in app.model.connectors.descriptors { await app.model.connectors.run(.connect, on: connector.id) }
            await app.model.reloadCatalog()
            @MainActor func shoot(_ name: String) async throws {
                for _ in 0..<10 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
                try app.snapshot(scale: 1).write(to: folder.appendingPathComponent("idioma-\(language.rawValue)-\(sizeOffset)-\(name).png"))
            }
            for (index, item) in app.model.connectors.railItems.enumerated() where item.destination != .settings {
                app.model.connectors.navigate(to: item.destination)
                try await shoot("trilho-\(index)")
            }
            app.model.connectors.navigate(to: .settings)
            for section in SettingsSection.allCases {
                app.model.settingsSection = section
                try await shoot("config-\(section.rawValue)")
            }
        }
    }
}
