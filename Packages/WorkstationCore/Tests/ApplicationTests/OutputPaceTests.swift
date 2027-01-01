import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// A saída de comandos e do terminal conforme a janela: nada se perde, e a tela só recebe no prazo.
@MainActor
@Suite("Saída de comandos e do terminal conforme a visibilidade", .serialized)
struct OutputPaceTests {
    private let pace = VirtualPace()

    /// Dorme em vez de girar, para não ocupar a thread principal.
    private func until(_ condition: () -> Bool) async {
        for _ in 0..<2_000 where !condition() { try? await Task.sleep(for: .milliseconds(1)) }
        #expect(condition())
    }

    // MARK: Comando

    @MainActor
    private final class Command {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        let port = FakeShellPort()
        let shell: ShellCommandsController
        let id: SessionID
        var inputs = 0
        var activity = ""
        var timeline: SessionTimeline?

        init(_ pace: VirtualPace) {
            var session = AgentSession(title: "S", project: "P", workingDirectory: "/projeto",
                                       selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
            session.draft = "!gerar"
            id = session.id
            sessions.pace = pace
            sessions.restore(sessions: [session], selected: id, favorites: [])
            shell = ShellCommandsController(sessions: sessions, port: port, shell: "/bin/zsh", home: "/casa", scheduler: pace)
            sessions.onStreamInput = { [weak self] in self?.inputs += 1 }
        }

        var stored: String { sessions.session(id)?.activities.first?.output ?? "" }
        var shown: String { timeline?.activity(activity)?.item.output ?? "" }
    }

    private func command(_ activity: WindowActivity) async throws -> Command {
        let command = Command(pace)
        command.shell.setActivity(activity)
        command.timeline = try #require(command.sessions.projection(command.id)?.timeline)
        command.shell.runDraft(command.id)
        command.activity = try #require(command.sessions.session(command.id)?.activities.first?.id)
        await until { command.port.last != nil }
        return command
    }

    @Test("a tela recebe no prazo de cada estado, contado do primeiro trecho", arguments: WindowActivity.allCases)
    func commandInterval(activity: WindowActivity) async throws {
        let command = try await command(activity)
        command.port.last?.emit("um\n")
        await until { command.inputs == 1 }
        #expect(command.shown == "")
        if let interval = RefreshPace(activity).command {
            #expect(pace.pending == 1)
            pace.advance(by: interval - .milliseconds(1))
            #expect(command.shown == "")
            pace.advance(by: .milliseconds(1))
            #expect(command.shown == "um" && command.stored == "um")
        } else {
            pace.advance(by: .seconds(60))
            #expect(pace.wakeups == 0 && command.shown == "")
            command.shell.setActivity(.visible)
            #expect(command.shown == "um")
        }
        // O fim não espera prazo nenhum.
        let now = pace.now
        command.port.last?.emit("dois")
        command.port.last?.finish(0)
        await until { command.sessions.session(command.id)?.activities.first?.state == .completed }
        #expect(command.shown == "um\ndois" && pace.now == now && pace.pending == 0)
    }

    @Test("gravar e anexar usam a saída atual sem adiantar a tela, e cada leitura libera um aviso novo")
    func commandReading() async throws {
        let command = try await command(.hidden)
        command.port.last?.emit("um\n")
        await until { command.inputs == 1 }
        command.sessions.absorbStreams()
        #expect(command.stored == "um" && command.shown == "")
        command.port.last?.emit("dois\n")
        await until { command.inputs == 2 }
        command.shell.attach(command.activity, to: command.id)
        #expect(command.sessions.session(command.id)?.context.first?.scope?.contains("um\ndois") == true)
        command.port.last?.emit("três")
        await until { command.inputs == 3 }
        #expect(command.sessions.currentSession(command.id)?.activities.first?.output == "um\ndois\ntrês")
        command.shell.setActivity(.covered)
        #expect(command.port.last?.terminated == false)
        command.shell.setActivity(.focused)
        #expect(command.shown == "um\ndois\ntrês")
        command.port.last?.finish(0)
    }

    @Test("uma rajada oculta gera um aviso só e fica no limite de linhas")
    func commandBurst() async throws {
        let command = try await command(.hidden)
        let output = ShellOutput()
        var warnings = 0
        for i in 0..<5000 where output.append("linha \(i)\n") { warnings += 1 }
        #expect(warnings == 1)
        let text = output.snapshot()
        #expect(text.isCut && text.text.hasSuffix("linha 4999") && text.text.split(separator: "\n").count < 2001)
        for i in 0..<5000 { command.port.last?.emit("linha \(i)\n") }
        command.port.last?.finish(0)
        await until { command.sessions.session(command.id)?.activities.first?.state == .completed }
        #expect(command.stored == text.text)
        #expect(command.inputs <= 1)
    }

    @Test("trocar de estado cem vezes no mesmo comando e no mesmo terminal não perde, não repete e deixa uma espera por fluxo no máximo")
    func manySwitches() async throws {
        let command = try await command(.focused)
        let (terminals, port, id) = await terminal(.focused)
        var text = ""
        for cycle in 0..<100 {
            for activity in [WindowActivity.visible, .covered, .hidden, .focused] {
                let line = "\(cycle)\(activity)\n", received = terminals.received(id)
                text += line
                command.port.last?.emit(line)
                port.last?.emit(line)
                await until { terminals.received(id) == received + 1 }
                // O aviso do comando é agrupado: só antes da volta o teste confere que tudo chegou.
                if activity == .focused {
                    await until { (command.sessions.currentSession(command.id)?.activities.first?.output ?? "") + "\n" == text }
                }
                for _ in 0..<2 {
                    command.shell.setActivity(activity)
                    terminals.setActivity(activity)
                }
                #expect(pace.pending <= 2)
                pace.advance(by: .milliseconds(7))
            }
            #expect(command.shown + "\n" == text && terminals.text(id) == text)
        }
        command.port.last?.finish(0)
    }

    // MARK: Terminal

    private func terminal(_ activity: WindowActivity) async -> (TerminalsController, FakeTerminalPort, SessionID) {
        let port = FakeTerminalPort()
        let terminals = TerminalsController(port: port, shell: "/bin/sh", scheduler: pace)
        terminals.setActivity(activity)
        let id = SessionID()
        await terminals.start(id, directory: "/sintetico")
        return (terminals, port, id)
    }

    @Test("o terminal segue o prazo de cada estado; oculto, nada acorda, e a volta gera uma revisão", arguments: WindowActivity.allCases)
    func terminalInterval(activity: WindowActivity) async {
        let (terminals, port, id) = await terminal(.focused)
        port.last?.emit("um ")
        await until { terminals.text(id) == "um " }
        terminals.setActivity(activity)
        let revision = terminals.revision(id), received = terminals.received(id), wakeups = pace.wakeups
        port.last?.emit("dois ")
        port.last?.emit("três")
        await until { terminals.received(id) == received + 2 }
        #expect(terminals.text(id) == "um ")
        if let interval = RefreshPace(activity).terminal {
            pace.advance(by: interval - .milliseconds(1))
            #expect(terminals.revision(id) == revision)
            pace.advance(by: .milliseconds(1))
        } else {
            pace.advance(by: .seconds(60))
            #expect(pace.wakeups == wakeups && terminals.revision(id) == revision)
            terminals.setActivity(.focused)
        }
        #expect(terminals.text(id) == "um dois três" && terminals.revision(id) == revision + 1)
    }

    @Test("oculto por muito tempo, o terminal processa a saída sem mexer na tela, com o mesmo resultado de estar em foco")
    func terminalLimits() async {
        let (terminals, port, id) = await terminal(.focused)
        port.last?.emit("começo\n")
        await until { terminals.revision(id) == 1 }
        terminals.setActivity(.hidden)
        var reference = TerminalScrollback()
        reference.append("começo\n")
        // Escapes e acentos partidos entre trechos, além do limite de linhas.
        var chunks = ["\u{1B}", "[3", "1me", "\u{301}dio\u{1B}[0m\r\n", "👩", "\u{200D}💻\n"]
        chunks += (0..<700).map { n in (0..<10).map { "linha \(n)-\($0)\n" }.joined() }
        let received = terminals.received(id)
        for chunk in chunks { reference.append(chunk); port.last?.emit(chunk) }
        await until { terminals.received(id) == received + chunks.count }
        #expect(terminals.revision(id) == 1 && terminals.text(id) == "começo\n" && terminals.droppedLines(id) == 0)
        terminals.setActivity(.visible)
        #expect(terminals.revision(id) == 2)
        #expect(terminals.text(id) == reference.text)
        #expect(terminals.droppedLines(id) == reference.droppedLines && reference.droppedLines > 0)
    }

    @Test("limpar e reiniciar oculto não trazem de volta o que esperava")
    func terminalRestart() async {
        let (terminals, port, id) = await terminal(.hidden)
        port.last?.emit("antigo ")
        await until { terminals.received(id) == 1 }
        await terminals.restart(id, directory: "/sintetico")
        port.last?.emit("novo")
        await until { terminals.received(id) == 2 }
        terminals.setActivity(.focused)
        #expect(terminals.text(id) == "novo")
        terminals.setActivity(.hidden)
        port.last?.emit(" fim")
        await until { terminals.received(id) == 3 }
        terminals.clear(id)
        terminals.setActivity(.focused)
        #expect(terminals.text(id) == "")
    }
}
