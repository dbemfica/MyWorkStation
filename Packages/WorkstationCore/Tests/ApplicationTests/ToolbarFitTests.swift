import Testing
@testable import Application

/// Escolhe a versão de uma barra pela largura, montando só uma por vez. Versão 0 é a mais completa.
@Suite("Versão da barra que cabe na largura")
struct ToolbarFitTests {
    /// Simula a tela: mede a versão mostrada até a escolha parar de mudar.
    private func settle(_ fit: inout ToolbarFit, widths: [Double]) -> Int {
        for _ in 0..<10 {
            let shown = fit.version
            fit.setWidth(widths[shown], of: shown)
            if fit.version == shown { return shown }
        }
        Issue.record("a escolha não estabilizou")
        return -1
    }

    @Test(arguments: [(700.0, 0), (600, 0), (599, 1), (400, 1), (399, 2), (100, 2)])
    func picksTheFullestVersionThatFits(available: Double, expected: Int) {
        var fit = ToolbarFit(versions: 3)
        fit.setAvailable(available)
        #expect(settle(&fit, widths: [600, 400, 0]) == expected)
    }

    @Test func resizingUsesTheKnownWidthsWithoutTryingAgain() {
        var fit = ToolbarFit(versions: 3)
        fit.setAvailable(500)
        #expect(settle(&fit, widths: [600, 400, 0]) == 1)
        fit.setAvailable(590)
        #expect(fit.version == 1)
        fit.setAvailable(600)
        #expect(fit.version == 0)
        fit.setAvailable(300)
        #expect(fit.version != 0)
    }

    /// O cronômetro do ditado muda a largura a cada segundo: não pode piscar entre versões.
    @Test func smallChangeInTheShownVersionShiftsTheOthers() {
        var fit = ToolbarFit(versions: 3)
        fit.setAvailable(500)
        #expect(settle(&fit, widths: [600, 400, 0]) == 1)
        fit.setWidth(402, of: 1)
        #expect(fit.version == 1)
        fit.setWidth(399, of: 1)
        #expect(fit.version == 1)
        fit.setWidth(290, of: 1)
        #expect(fit.version == 0, "sobrou espaço para a versão completa")
    }

    /// Uma estimativa errada é corrigida ao medir; não pode criar um vai e vem.
    @Test func wrongEstimateSettlesBack() {
        var fit = ToolbarFit(versions: 3)
        fit.setAvailable(500)
        #expect(settle(&fit, widths: [600, 400, 0]) == 1)
        #expect(settle(&fit, widths: [600, 290, 0]) == 1)
        #expect(settle(&fit, widths: [600, 290, 0]) == 1)
    }

    @Test func newContentTriesTheFullVersionAgain() {
        var fit = ToolbarFit(versions: 3)
        fit.setAvailable(500)
        #expect(settle(&fit, widths: [600, 400, 0]) == 1)
        fit.contentChanged()
        #expect(fit.version == 0)
        #expect(settle(&fit, widths: [450, 380, 0]) == 0)
    }

    /// A tela só informa a largura quando ela muda: a medida da versão mostrada continua valendo.
    @Test func newContentKeepsTheWidthOfTheShownVersion() {
        var fit = ToolbarFit(versions: 3)
        fit.setAvailable(700)
        #expect(settle(&fit, widths: [600, 400, 0]) == 0)
        fit.contentChanged()
        fit.setAvailable(500)
        #expect(fit.version == 1)
    }

    @Test func roundingDoesNotRejectAnExactFit() {
        var fit = ToolbarFit(versions: 2)
        fit.setAvailable(500)
        fit.setWidth(500.3, of: 0)
        #expect(fit.version == 0)
    }

    /// Antes da primeira medida da janela não há o que escolher.
    @Test func withoutAvailableWidthShowsTheFullVersion() {
        var fit = ToolbarFit(versions: 3)
        fit.setWidth(600, of: 0)
        #expect(fit.version == 0)
    }
}
