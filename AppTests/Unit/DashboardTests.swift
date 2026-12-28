import AppKit
import Testing
import Domain
@testable import Application

@MainActor
@Suite("Dashboard: textos e ligação com o app")
struct DashboardTests {
    private let zone = TimeZone(identifier: "America/Sao_Paulo")!

    private func date(_ text: String) -> Date { try! Date(text, strategy: .iso8601) }

    private func item(kind: DashboardItem.Kind = .issue, phase: DashboardItem.Phase = .todo, status: String? = nil, due: String? = nil) -> DashboardItem {
        DashboardItem(source: AppModel.gitHubID, service: "GitHub", kind: kind, kindLabel: kind == .pullRequest ? "PR" : "Issue", reference: "#12",
                      project: "exemplo/app", title: "Título", phase: phase, status: status, due: due.map(date))
    }

    // MARK: Textos

    @Test("a seção do plano diz o que mostra, e a dica usa o mesmo nome")
    func planTitle() {
        #expect(DashboardLabels.planTitle == "Minhas tarefas e PRs")
        #expect(DashboardLabels.planHint == "Ir para Minhas tarefas e PRs")
    }

    @Test("o total da semana diz o que conta, no singular e no plural")
    func workloadLabel() {
        #expect(DashboardLabels.workload(0) == "tarefas e PRs")
        #expect(DashboardLabels.workload(1) == "tarefa ou PR")
        #expect(DashboardLabels.workload(37) == "tarefas e PRs")
    }

    @Test("a semana mostra o mês uma vez só quando não muda")
    func weekLabel() {
        let same = DashboardWeek.containing(date("2026-12-23T10:00:00-03:00"), timeZone: zone)
        #expect(DashboardLabels.week(same, timeZone: zone) == "21–27 de dezembro")
        let turning = DashboardWeek.containing(date("2026-12-30T10:00:00-03:00"), timeZone: zone)
        #expect(DashboardLabels.week(turning, timeZone: zone) == "28 de dezembro – 3 de janeiro")
    }

    @Test("a hora da leitura fica relativa até um dia")
    func updatedLabel() {
        let now = date("2026-12-23T10:00:00-03:00")
        #expect(DashboardLabels.updated(now.addingTimeInterval(-20), now: now, timeZone: zone) == "Atualizado agora")
        #expect(DashboardLabels.updated(now.addingTimeInterval(-5 * 60), now: now, timeZone: zone) == "Atualizado há 5 min")
        #expect(DashboardLabels.updated(now.addingTimeInterval(-3 * 3600), now: now, timeZone: zone) == "Atualizado há 3 h")
        #expect(DashboardLabels.updated(now.addingTimeInterval(-50 * 3600), now: now, timeZone: zone) == "Atualizado em 21 de dezembro")
    }

    @Test("o prazo vira atrasado, hoje ou a data")
    func dueChips() {
        let today = date("2026-12-23T10:00:00-03:00")
        func texts(_ item: DashboardItem) -> [String] {
            DashboardLabels.chips(item, in: .plan, today: today, timeZone: zone).map(\.text)
        }
        #expect(texts(item(due: "2026-12-21T00:00:00Z")) == ["Atrasado · 21 de dez."])
        #expect(texts(item(due: "2026-12-23T00:00:00Z")) == ["Hoje"])
        #expect(texts(item(phase: .active, due: "2026-12-24T00:00:00Z")) == ["Em andamento", "24 de dez."])
        #expect(texts(item()) == [])
    }

    @Test("o PR mostra a situação conforme a seção")
    func pullRequestChips() {
        func texts(_ item: DashboardItem, _ section: DashboardSection) -> [String] {
            DashboardLabels.chips(item, in: section, today: Date(), timeZone: zone).map(\.text)
        }
        #expect(texts(item(kind: .pullRequest), .plan) == ["PR aberto"])
        #expect(texts(item(kind: .pullRequest, status: "Aprovado"), .plan) == ["Aprovado"])
        #expect(texts(item(kind: .pullRequest), .reviews) == ["Revisão pedida"])
        #expect(texts(item(kind: .pullRequest), .delivered) == ["Mesclado"])
        #expect(texts(item(), .delivered) == ["Concluído"])
    }

    // MARK: Modelo

    @Test("o app abre em Agentes e não consulta o Dashboard sem a tela")
    func launchReadsNothing() async {
        let model = await TestModel.make(connecting: TestModel.service)
        #expect(model.connectors.destination == .agents)
        #expect(model.dashboard.lastRead == nil)
    }

    @Test("a origem conectada é lida, guardada em arquivo próprio e some ao desconectar")
    func readsAndForgets() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-unit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        NSApplication.shared.setActivationPolicy(.prohibited)
        let model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, storeDirectory: folder))
        await model.start()
        await model.connectors.run(.connect, on: TestModel.service)
        await model.dashboard.refresh()
        #expect(model.dashboard.summary.sources == [TestModel.service])
        #expect(model.dashboard.summary.commits.count == 18)
        let file = folder.appendingPathComponent("dashboard.json")
        try await TestModel.waitUntil("arquivo gravado") { FileManager.default.fileExists(atPath: file.path) }

        await model.connectors.run(.disconnect, on: TestModel.service)
        #expect(model.dashboard.summary.sources.isEmpty)
        try await TestModel.waitUntil("dados apagados do arquivo") {
            (try? String(contentsOf: file, encoding: .utf8))?.contains("Commit fictício") == false
        }
    }

    @Test("a issue com sessão ligada passa para Em andamento, menos se a sessão foi arquivada")
    func linkedSessionMovesTheIssue() async throws {
        let model = await TestModel.make(connecting: AppModel.gitHubID)
        await model.dashboard.refresh()
        #expect(model.dashboard.errors.isEmpty)
        #expect(model.dashboard.summary.planned.contains { $0.reference == "#101" })

        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.mutate(id) {
            $0.linkedIssue = LinkedIssue(connector: AppModel.gitHubID, repository: "Exemplo/Simulado", number: 101, title: "Exportar logs em JSON")
        }
        model.dashboard.update()
        #expect(model.dashboard.summary.active.contains { $0.reference == "#101" })

        model.sessions.mutate(id) { $0.archivedAt = Date() }
        model.dashboard.update()
        #expect(model.dashboard.summary.planned.contains { $0.reference == "#101" })
    }

    @Test("uma operação confirmada no app faz a próxima abertura reler o plano")
    func operationsExpireThePlan() async throws {
        let model = await TestModel.make(connecting: TestModel.service)
        await model.dashboard.refresh()
        let before = try #require(model.dashboard.lastRead)
        await model.dashboard.refresh()
        #expect(model.dashboard.lastRead == before)
        await model.runConfirmed()
        await model.dashboard.refresh()
        #expect(try #require(model.dashboard.lastRead) > before)
    }
}
