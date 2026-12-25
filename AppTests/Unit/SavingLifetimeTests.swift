import AppKit
import Domain
import Application
import TestSupport
import Testing

@MainActor
@Suite("Gravação depois que o modelo sai de cena")
struct SavingLifetimeTests {
    /// A escrita em andamento continua sem o modelo; a versão que esperava por ela não tem mais o que retratar.
    @Test("liberar o modelo durante uma gravação não derruba o processo")
    func releasingTheModelDuringAWriteIsSafe() async throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let store = GatedPersistence(gated: true)
        var model: AppModel? = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, store: store))
        weak let released = model
        let saver = try #require(model?.saver)
        saver.markDirty()
        try await TestModel.waitUntil("primeira gravação começou") { store.started > 0 }
        saver.markDirty()
        // O intervalo vence com a primeira escrita ainda presa: a segunda fica à espera dela.
        try await Task.sleep(for: .milliseconds(600))
        model = nil
        try await TestModel.waitUntil("modelo liberado") { released == nil }
        store.release()
        try await TestModel.waitUntil("primeira gravação concluída") { store.saved.count == 1 }
        #expect(await saver.drain())
        #expect(store.saved.count == 1)
    }
}
