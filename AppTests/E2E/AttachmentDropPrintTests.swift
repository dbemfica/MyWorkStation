import Domain
import Foundation
import Testing

/// Gera imagens do aviso de soltar anexos para revisão visual. Só roda quando a pasta de saída é informada em
/// `TEST_RUNNER_MW_PRINTS`; na suíte normal fica desligado.
@MainActor
@Suite("Prints do arraste de anexos", .serialized, .enabled(if: ProcessInfo.processInfo.environment["MW_PRINTS"] != nil))
struct AttachmentDropPrintTests {
    @Test(arguments: [900, 1364])
    func overlay(width: Int) async throws {
        let folder = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["MW_PRINTS"]))
        try await HeadlessApp.run(size: CGSize(width: width, height: 820)) { app in
            let selection = AgentSelection(providerID: ConnectorID("simulated-agent"), modelID: "sintetico")
            var session = AgentSession(title: "Relatório de vendas", project: "Exemplo", selection: selection)
            let turns = [("Resuma os números do trimestre.", "As vendas cresceram **12%** no trimestre, puxadas pela linha de assinaturas."),
                         ("Quais são os próximos passos?", "1. Revisar a planilha de metas\n2. Conferir o vídeo de demonstração\n3. Preparar o documento final")]
            for (index, turn) in turns.enumerated() {
                let run = RunID("turno-\(index)")
                session.messages.append(Message(role: .user, text: turn.0, selection: selection, runID: run))
                session.messages.append(Message(role: .agent, text: turn.1, state: .completed, selection: selection, runID: run))
            }
            app.model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
            try await app.press("Agentes")
            let area = try await app.wait("área de soltar") {
                app.window.contentView.flatMap { HeadlessApp.view(AttachmentDropView.self, in: $0) }
            }
            let drag = FakeDrag(files: ["relatorio.pdf", "metas.xlsx", "demonstracao.mp4"].map { URL(fileURLWithPath: "/exemplo/\($0)") })
            defer { drag.release() }
            _ = area.draggingEntered(drag)
            try await app.waitUntil("aviso visível") { app.element(id: "attachment-drop-overlay") != nil }
            // A animação de entrada termina antes da foto.
            for _ in 0..<15 { try await Task.sleep(for: .milliseconds(30)); app.window.contentView?.layoutSubtreeIfNeeded() }
            try app.snapshot().write(to: folder.appendingPathComponent("arrastar-anexos-\(width).png"))
        }
    }
}
