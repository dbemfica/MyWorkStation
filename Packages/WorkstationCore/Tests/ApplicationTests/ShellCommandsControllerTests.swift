import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Comandos do usuário com !")
struct ShellCommandsControllerTests {
    private func settle(_ condition: () -> Bool) async {
        for _ in 0..<500 where !condition() { try? await Task.sleep(for: .milliseconds(3)) }
        #expect(condition())
    }

    private func make(_ draft: String = "!git status", runtime: FakeAgentRuntime? = nil,
                      configure: (inout AgentSession) -> Void = { _ in }) -> (SessionsController, ShellCommandsController, FakeShellPort, SessionID) {
        var s = AgentSession(title: "S", project: "P", workingDirectory: "/projeto",
                             selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
        s.draft = draft
        configure(&s)
        let sessions = SessionsController(runtimeResolver: { _ in runtime })
        sessions.restore(sessions: [s], selected: s.id, favorites: [])
        let port = FakeShellPort()
        return (sessions, ShellCommandsController(sessions: sessions, port: port, shell: "/bin/zsh", home: "/casa", outputInterval: .milliseconds(10)), port, s.id)
    }

    @Test("roda na pasta da sessão sem chamar o agente e guarda contexto e status")
    func runsWithoutTheAgent() async {
        let runtime = FakeAgentRuntime(providerID: ConnectorID("fake"))
        let note = ContextItem(kind: .note, source: nil, title: "Nota", externalID: nil, scope: nil)
        let (sessions, shell, port, id) = make(runtime: runtime) { $0.context = [note] }
        #expect(shell.runDraft(id))
        await settle { port.last != nil }
        #expect(port.started.first == FakeShellPort.Start(command: "git status", directory: "/projeto", shell: "/bin/zsh"))
        port.last?.emit("\u{1B}[31mlimpo\u{1B}[0m\n")
        port.last?.finish(0)
        await settle { sessions.session(id)?.activities.first?.state == .completed }
        let s = sessions.session(id)!
        #expect(s.activities.first?.output == "limpo")
        #expect(s.activities.first?.exitCode == 0)
        #expect(s.draft.isEmpty && s.messages.isEmpty && s.status == .available && s.context == [note])
        #expect(!sessions.isRunning(id))
        #expect(sessions.projection(id)?.thread.isEmpty == false)
    }

    @Test("rascunho sem comando não roda; sem pasta, usa a pasta pessoal")
    func requirements() async {
        let (_, empty, port, id) = make("! ")
        #expect(!empty.runDraft(id))
        #expect(port.started.isEmpty)
        let (_, shell, other, homeless) = make { $0.workingDirectory = nil }
        #expect(shell.runDraft(homeless))
        await settle { other.started.first?.directory == "/casa" }
    }

    @Test("código diferente de zero falha, interromper encerra e erro ao abrir aparece")
    func outcomes() async {
        let (sessions, shell, port, id) = make()
        shell.runDraft(id)
        await settle { port.last != nil }
        port.last?.finish(2)
        await settle { sessions.session(id)?.activities.last?.state == .failed }
        #expect(sessions.session(id)?.activities.last?.exitCode == 2)

        sessions.updateDraft(id, "!sleep 30")
        shell.runDraft(id)
        await settle { port.started.count == 2 }
        let second = sessions.session(id)!.activities.last!.id
        shell.stop(second)
        await settle { sessions.session(id)?.activities.last?.state == .declined }
        #expect(port.last?.terminated == true)

        port.failure = NormalizedError(code: "x", message: "Shell não encontrado.")
        sessions.updateDraft(id, "!ls")
        shell.runDraft(id)
        await settle { sessions.session(id)?.activities.last?.state == .failed }
        #expect(sessions.session(id)?.activities.last?.output == "Shell não encontrado.")
    }

    @Test("interromper antes de o processo abrir também o encerra")
    func stopBeforeStart() async {
        let (sessions, shell, port, id) = make()
        shell.runDraft(id)
        shell.stop(sessions.session(id)!.activities[0].id)
        await settle { sessions.session(id)?.activities.first?.state == .declined }
        #expect(port.last?.terminated != false)
    }

    @Test("rajada vira poucas publicações e o fim da saída fica")
    func batches() async {
        let (sessions, shell, port, id) = make()
        let timeline = sessions.projection(id)?.timeline
        shell.runDraft(id)
        await settle { port.last != nil }
        let rebuilds = timeline?.rebuilds
        var changes = 0
        sessions.onChange = { changes += 1 }
        for i in 0..<5000 { port.last?.emit("linha \(i)\n") }
        await settle { sessions.session(id)?.activities.first?.output.hasSuffix("linha 4999") == true }
        #expect(changes < 100)
        #expect(timeline?.rebuilds == rebuilds, "a saída não refaz a estrutura da conversa")
        port.last?.finish(0)
        await settle { sessions.session(id)?.activities.first?.state == .completed }
    }

    @Test("apagar a sessão ou rebobinar para antes do comando encerra o processo")
    func removalStops() async {
        let (sessions, shell, port, id) = make()
        shell.runDraft(id)
        await settle { port.last != nil }
        sessions.deleteSession(id)
        shell.sessionsRemoved([id])
        await settle { port.last?.terminated == true }

        let prompt = Message(role: .user, text: "Oi")
        let (rewound, other, process, open) = make(runtime: FakeAgentRuntime(providerID: ConnectorID("fake"))) { $0.messages = [prompt] }
        other.runDraft(open)
        await settle { process.last != nil }
        #expect(rewound.editFromMessage(open, messageID: prompt.id))
        await settle { process.last?.terminated == true }
    }

    @Test("o comando aparece em bloco próprio mesmo com as ações ocultas")
    func ownBlock() {
        let (sessions, shell, _, id) = make()
        shell.runDraft(id)
        sessions.updateDraft(id, "!pwd")
        shell.runDraft(id)
        let blocks = ConversationTurn.blocks(in: sessions.session(id)!, hideActivity: true)
        #expect(blocks.count == 2)
        #expect(blocks.allSatisfy { $0.userCommand != nil })
    }

    @Test("anexar leva comando, código e só o fim da saída")
    func attaches() {
        let (sessions, shell, _, id) = make()
        var item = ActivityItem(id: "c", kind: .command, title: "swift test", output: String(repeating: "x", count: 20_000) + "FIM", exitCode: 1, state: .failed)
        item.startedByUser = true
        sessions.mutate(id) { $0.activities = [item] }
        shell.attach("c", to: id)
        let context = sessions.session(id)!.context
        #expect(context.count == 1 && context[0].kind == .note)
        let scope = context[0].scope ?? ""
        #expect(scope.contains("swift test") && scope.contains("Código de saída: 1") && scope.contains("FIM"))
        #expect(scope.count < 12_500)
    }

    @Test("ao reabrir o app, o comando em andamento consta interrompido")
    func restore() {
        let (sessions, shell, _, id) = make()
        shell.runDraft(id)
        let state = PersistedState(sessions: [sessions.session(id)!], selectedSessionID: id, preferences: Preferences(), projects: [])
        #expect(state.preparedForRestore().sessions[0].activities[0].state == .declined)
    }

    @Test("a projeção só avisa quando o modo muda, e a sugestão do agente não vira comando")
    func projectionMode() {
        let (sessions, _, _, id) = make("")
        let projection = sessions.projection(id)!
        final class Flag: @unchecked Sendable { var count = 0 }
        let flag = Flag()
        sessions.updateDraft(id, "!l")
        #expect(projection.draftMode == .shell(canRun: true))
        withObservationTracking { _ = projection.draftMode } onChange: { flag.count += 1 }
        sessions.updateDraft(id, "!ls")
        #expect(flag.count == 0)
        sessions.updateDraft(id, "")
        #expect(projection.draftMode == .message)
        sessions.mutate(id) { $0.promptSuggestion = "!rm -rf exemplo" }
        #expect(sessions.acceptPromptSuggestion(id))
        #expect(projection.draftMode == .message)
    }
}
