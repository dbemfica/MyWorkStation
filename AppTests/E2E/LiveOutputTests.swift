import AppKit
@testable import Application
import Domain
import Testing

extension AppFlowTests {
    /// Só a tela montada mostra se a linha da ação reaproveita o visor quando a saída cresce.
    @Test("saída aberta de um comando em andamento recebe só o trecho novo, no mesmo visor")
    func openOutputGrowsInPlace() async throws {
        try await HeadlessApp.run { app in
            let run = RunID("turno-sintetico")
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var session = AgentSession(title: "Saída sintética", project: "Exemplo", selection: selection, status: .running)
            session.messages = [Message(role: .user, text: "Rode", selection: selection, runID: run),
                                Message(role: .agent, text: "Rodando", state: .streaming, selection: selection, runID: run)]
            session.activeRunID = run
            let start = String(repeating: "linha sintética\n", count: 500)
            session.activities = [ActivityItem(id: "c", runID: run, kind: .command, title: "comando-longo", output: start,
                                               state: .running, startedAt: Date(timeIntervalSince1970: 0))]
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            try await app.press("Ações do agente: 1 comando")
            try await app.press("Comando: comando-longo")
            @MainActor func output() -> OutputScrollView? {
                app.window.contentView.flatMap { HeadlessApp.view(OutputScrollView.self, in: $0) }
            }
            let view = try await app.wait("saída aberta") { output() }
            try await app.waitUntil("texto inicial") { view.output.string == start }
            #expect(view.frame.height == 220)
            #expect(view.contentView.bounds.minY == 0)

            let written = view.writtenCharacters
            for i in 0..<10 {
                app.model.sessions.mutate(session.id, .stream(message: nil, activities: ["c"])) {
                    $0.activities[0].appendOutput("item \(i)\n")
                }
                app.window.contentView?.layoutSubtreeIfNeeded()
            }
            try await app.waitUntil("texto novo") { view.output.string.hasSuffix("item 9\n") }
            #expect(output() === view)
            #expect(view.writtenCharacters - written == 10 * 7)
        }
    }
}
