import AppKit
import SwiftUI
import Testing
import Domain
import TestSupport
@testable import Application

/// Relógios e efeitos conforme a janela. As regras ficam em tipos testáveis; o desenho, nas views.
@MainActor
@Suite("Relógios e movimento conforme a janela")
struct WindowMotionTests {
    @Test("o relógio dispara no intervalo do estado, a partir da data dada; suspenso, não tem próximo disparo")
    func schedule() {
        let start = Date(timeIntervalSinceReferenceDate: 1_000)
        func ticks(_ interval: Duration?, from now: TimeInterval = 1_000, _ count: Int = 4) -> [TimeInterval] {
            Array(PacedSchedule(start: start, interval: interval).entries(from: Date(timeIntervalSinceReferenceDate: now), mode: .normal).prefix(count))
                .map(\.timeIntervalSinceReferenceDate)
        }
        #expect(ticks(.seconds(1)) == [1_000, 1_001, 1_002, 1_003])
        #expect(ticks(.seconds(5)) == [1_000, 1_005, 1_010, 1_015])
        #expect(ticks(.seconds(60), from: 1_090, 2) == [1_060, 1_120], "o primeiro vale já, e o ritmo continua o da data")
        #expect(ticks(nil) == [1_000])
        #expect(ticks(nil, from: 5_000) == [5_000])
    }

    private func window(_ monitor: WindowActivityMonitor) -> (NSWindow, WindowPresentation) {
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        let presentation = WindowPresentation()
        monitor.attach(window, presentation)
        monitor.evaluate()
        return (window, presentation)
    }

    @Test("só há movimento em foco, e o que chega junto com a volta aparece direto")
    func movesOnlyInFocus() async throws {
        let monitor = WindowActivityMonitor(fixed: .focused)
        let (window, presentation) = window(monitor)
        #expect(presentation.moves)
        for activity in [WindowActivity.visible, .covered, .hidden] {
            monitor.simulate(activity)
            #expect(!presentation.moves && !presentation.animates)
            monitor.simulate(.focused)
            #expect(presentation.animates && !presentation.moves)
            try await TestModel.waitUntil("o movimento volta") { presentation.moves }
        }
        _ = window
    }

    @Test("a volta ao foco avisa cada conversa da janela uma vez, depois de os dados chegarem")
    func resumeCallback() {
        let monitor = WindowActivityMonitor(fixed: .focused)
        let (first, a) = window(monitor), (second, b) = window(monitor)
        var log: [String] = []
        monitor.onChange = { activity, _ in log.append("\(activity)") }
        let token = UUID()
        monitor.show(SessionID(), in: a, token: token) { log.append("a") }
        monitor.show(SessionID(), in: b, token: UUID()) { log.append("b") }
        monitor.simulate(.hidden)
        monitor.simulate(.visible)
        monitor.hide(token: token)
        log = []
        monitor.simulate(.focused)
        monitor.simulate(.focused)
        #expect(log == ["focused", "b"])
        _ = (first, second)
    }

    @Test("o que chegou longe do foco conta como já mostrado; o que chega depois surge")
    func absorbs() throws {
        let sessions = SessionsController(runtimeResolver: { _ in nil })
        var session = AgentSession(title: "S", project: "P", selection: AgentSelection(providerID: ConnectorID("fake"), modelID: "m"))
        session.messages = [Message(role: .user, text: "Antiga")]
        sessions.restore(sessions: [session], selected: session.id, favorites: [])
        let timeline = try #require(sessions.projection(session.id)?.timeline)
        let entrances = EntranceMemory(), fades = BlockFadeMemory()
        entrances.seed { timeline.openingKeys }
        fades.seed(timeline.openingMessages)

        let question = Message(role: .user, text: "Nova"), done = Message(role: .agent, text: "Um\n\nDois")
        let streaming = Message(role: .agent, text: "Um\n\nDois\n\n", state: .streaming)
        sessions.mutate(session.id) { $0.messages += [question, done, streaming] }
        let new = timeline.entranceKeys.subtracting(timeline.openingKeys)
        #expect(!new.isEmpty && new.allSatisfy { entrances.shouldEnter($0, reduceMotion: false) })
        entrances.absorb(timeline.entranceKeys)
        fades.absorb(timeline.shownMessages)
        #expect(new.allSatisfy { !entrances.shouldEnter($0, reduceMotion: false) })
        #expect(!fades.shouldFade(done.id, block: 1, reduceMotion: false))
        #expect(!fades.shouldFade(streaming.id, block: 0, reduceMotion: false))
        #expect(fades.shouldFade(streaming.id, block: 2, reduceMotion: false))
        #expect(entrances.shouldEnter("depois", reduceMotion: false))
    }

    @Test("o indicador parado ocupa o mesmo espaço do animado")
    func spinnerSize() {
        let monitor = WindowActivityMonitor(fixed: .focused)
        let (window, presentation) = window(monitor)
        func size() -> CGSize { NSHostingView(rootView: ActivitySpinner().environment(\.windowPresentation, presentation)).fittingSize }
        let animated = size()
        monitor.simulate(.visible)
        #expect(size() == animated && animated.width > 0)
        _ = window
    }
}
