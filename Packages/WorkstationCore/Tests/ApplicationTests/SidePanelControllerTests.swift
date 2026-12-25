import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

@MainActor
@Suite("Fase 6: painel direito e ferramentas ao lado da conversa")
struct SidePanelControllerTests {
    // MARK: Estado por sessão

    @Test("cada sessão lembra as próprias abas e a largura")
    func statePerSession() {
        let panels = SidePanelController()
        let a = SessionID(), b = SessionID()
        panels.open(.terminal, in: a)
        panels.setWidth(500, in: a)
        panels.open(.browser, in: b)
        #expect(panels.state(for: a).tabs == [.terminal])
        #expect(panels.state(for: a).width == 500)
        #expect(panels.state(for: b).tabs == [.browser])
        #expect(panels.state(for: SessionID()).tabs.isEmpty)
    }

    @Test("o estado sai e volta pela persistência e avisa mudanças")
    func persistence() {
        let panels = SidePanelController()
        var changes = 0
        panels.onChange = { changes += 1 }
        let a = SessionID()
        panels.open(.diff, in: a)
        panels.toggleCollapsed(in: a)
        #expect(changes == 2)
        let restored = SidePanelController()
        restored.restore(panels.persisted)
        #expect(restored.state(for: a) == panels.state(for: a))
    }

    @Test("abrir outra sessão ao lado não abre a própria sessão e some quando ela é apagada")
    func sessionBeside() {
        let panels = SidePanelController()
        let a = SessionID(), b = SessionID()
        panels.openSession(a, beside: a)
        #expect(panels.state(for: a).tabs.isEmpty)
        panels.openSession(b, beside: a)
        #expect(panels.state(for: a).selected == .session(b))
        panels.sessionRemoved(b)
        #expect(panels.state(for: a).tabs.isEmpty)
    }

    // MARK: Terminal

    @Test("o terminal abre no diretório da sessão com o shell do usuário e acumula a saída")
    func terminalStarts() async {
        let port = FakeTerminalPort()
        let terminals = TerminalsController(port: port, shell: "/bin/zsh")
        let id = SessionID()
        await terminals.start(id, directory: "/repo")
        #expect(port.started.map(\.directory) == ["/repo"])
        #expect(port.started.map(\.shell) == ["/bin/zsh"])
        port.last?.emit("\u{1B}[32m$\u{1B}[0m ls\r\n")
        await terminals.waitForOutput(id, containing: "ls")
        #expect(terminals.text(id) == "$ ls\n")
        await terminals.send(id, "pwd\n")
        #expect(port.last?.written == ["pwd\n"])
    }

    @Test("iniciar de novo com o terminal vivo reaproveita o processo e o scrollback")
    func scrollbackSurvives() async {
        let port = FakeTerminalPort()
        let terminals = TerminalsController(port: port, shell: "/bin/sh")
        let id = SessionID()
        await terminals.start(id, directory: "/repo")
        port.last?.emit("ola\n")
        await terminals.waitForOutput(id, containing: "ola")
        await terminals.start(id, directory: "/repo")
        #expect(port.started.count == 1)
        #expect(terminals.text(id).contains("ola"))
    }

    @Test("o fim do shell fica marcado e reiniciar abre outro processo")
    func terminalExit() async {
        let port = FakeTerminalPort()
        let terminals = TerminalsController(port: port, shell: "/bin/sh")
        let id = SessionID()
        await terminals.start(id, directory: "/repo")
        port.last?.finish()
        await terminals.waitUntilStopped(id)
        #expect(terminals.isRunning(id) == false)
        #expect(terminals.text(id).contains("[processo encerrado]"))
        await terminals.restart(id, directory: "/repo")
        #expect(port.started.count == 2)
        #expect(terminals.isRunning(id))
    }

    @Test("falha ao abrir o pseudo-terminal vira mensagem, sem processo")
    func terminalFailure() async {
        let port = FakeTerminalPort()
        port.failure = NormalizedError(code: "pty", message: "Sem pseudo-terminal.")
        let terminals = TerminalsController(port: port, shell: "/bin/sh")
        let id = SessionID()
        await terminals.start(id, directory: "/repo")
        #expect(terminals.isRunning(id) == false)
        #expect(terminals.error(id) == "Sem pseudo-terminal.")
    }

    // MARK: Captura de janela e dispositivo

    func sessions() -> (SessionsController, SessionID) {
        let runtime = FakeAgentRuntime(providerID: ConnectorID("codex"))
        runtime.capabilities = AgentRuntimeCapabilities(imageAttachments: true)
        let sessions = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        let id = sessions.createSession(project: "P", workingDirectory: "/repo")
        sessions.setSelection(id, AgentSelection(providerID: runtime.providerID, modelID: "gpt"))
        return (sessions, id)
    }

    func importer() -> CaptureController.ImageImporter {
        { data, name in .image(path: "/tmp/\(name).png", name: name, mediaType: "image/png", byteCount: data.count) }
    }

    @Test("capturar uma janela anexa a imagem e põe app, título e texto de acessibilidade no contexto")
    func captureWindow() async throws {
        let (sessions, id) = sessions()
        let windows = FakeWindowCapture()
        let capture = CaptureController(sessions: sessions, windows: windows, devices: FakeDevices(), importImage: importer())
        let list = try await capture.windows()
        #expect(list.map(\.appName) == ["Notas"])
        let error = await capture.attachWindow(list[0], to: id)
        #expect(error == nil)
        let session = try #require(sessions.session(id))
        #expect(session.draftAttachments.map(\.name) == ["Notas — Lista"])
        let note = try #require(session.context.first)
        #expect(note.kind == .note)
        #expect(note.title == "Janela: Notas — Lista")
        #expect(note.scope?.contains("Comprar pão") == true)
    }

    @Test("sem permissão de gravação de tela, a captura explica e não anexa nada")
    func captureDenied() async {
        let (sessions, id) = sessions()
        let windows = FakeWindowCapture()
        windows.failure = NormalizedError(code: "screen-recording", message: "Permita a gravação de tela.")
        let capture = CaptureController(sessions: sessions, windows: windows, devices: FakeDevices(), importImage: importer())
        let error = await capture.attachWindow(CapturableWindow(id: 1, appName: "Notas", title: "Lista"), to: id)
        #expect(error == "Permita a gravação de tela.")
        #expect(sessions.session(id)?.draftAttachments.isEmpty == true)
    }

    @Test("a tela do dispositivo vai para o compositor como imagem")
    func deviceScreenshot() async throws {
        let (sessions, id) = sessions()
        let devices = FakeDevices()
        let capture = CaptureController(sessions: sessions, windows: FakeWindowCapture(), devices: devices, importImage: importer())
        let list = try await capture.devices()
        let iphone = try #require(list.first { $0.platform == .iOSSimulator })
        let error = await capture.attachDevice(iphone, to: id)
        #expect(error == nil)
        #expect(sessions.session(id)?.draftAttachments.map(\.name) == ["Tela de iPhone 17"])
        #expect(devices.screenshots == [iphone.id])
    }
}
