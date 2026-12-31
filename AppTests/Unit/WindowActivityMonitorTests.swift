import AppKit
import Testing
import Domain
import Application

/// O estado de cada janela, com fatos sintéticos e um centro de notificações próprio: nenhuma janela é mostrada.
@MainActor
@Suite("Janelas observadas")
struct WindowActivityMonitorTests {
    @MainActor
    private final class Desk {
        let center = NotificationCenter()
        var facts: [ObjectIdentifier: WindowFacts] = [:]
        /// O acompanhamento não segura as janelas; aqui, quem segura é o teste.
        private var windows: [NSWindow] = []
        var changes: [(overall: WindowActivity, threads: [SessionID: WindowActivity])] = []
        private(set) lazy var monitor: WindowActivityMonitor = {
            let monitor = WindowActivityMonitor(center: center) { [weak self] in self?.facts[ObjectIdentifier($0)] ?? WindowFacts(isOpen: false) }
            monitor.onChange = { [weak self] in self?.changes.append(($0, $1)) }
            return monitor
        }()

        func window(_ facts: WindowFacts = WindowFacts()) -> (NSWindow, WindowPresentation) {
            let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
            window.isReleasedWhenClosed = false
            windows.append(window)
            self.facts[ObjectIdentifier(window)] = facts
            let presentation = WindowPresentation()
            monitor.attach(window, presentation)
            monitor.evaluate()
            return (window, presentation)
        }

        /// Muda os fatos e avisa como o AppKit faz.
        func set(_ window: NSWindow, _ facts: WindowFacts, _ name: Notification.Name) async {
            self.facts[ObjectIdentifier(window)] = facts
            center.post(name: name, object: window)
            while monitor.isEvaluationPending { await Task.yield() }
        }
    }

    private let desk = Desk()

    private func facts(_ activity: WindowActivity) -> WindowFacts {
        switch activity {
        case .hidden: WindowFacts(isMiniaturized: true)
        case .covered: WindowFacts(isUnoccluded: false, isKey: false)
        case .visible: WindowFacts(isKey: false)
        case .focused: WindowFacts()
        }
    }

    @Test("as doze mudanças de estado chegam uma vez; repetir o aviso não muda nada")
    func transitions() async {
        let (window, presentation) = desk.window()
        for old in WindowActivity.allCases {
            for new in WindowActivity.allCases where new != old {
                await desk.set(window, facts(old), NSWindow.didChangeOcclusionStateNotification)
                let count = desk.changes.count, resumes = presentation.resumes
                await desk.set(window, facts(new), NSWindow.didChangeOcclusionStateNotification)
                await desk.set(window, facts(new), NSWindow.didChangeOcclusionStateNotification)
                #expect(desk.changes.count == count + 1 && desk.changes.last?.overall == new)
                #expect(presentation.activity == new && presentation.pace == RefreshPace(new))
                #expect(presentation.animates == (new == .focused))
                #expect(presentation.resumes == resumes + (new == .focused ? 1 : 0))
            }
        }
    }

    @Test("abrir oculta não passa por foco, e cada aviso do sistema recalcula")
    func startsHidden() async {
        let (window, presentation) = desk.window(facts(.hidden))
        #expect(presentation.activity == .hidden && desk.changes.map(\.overall) == [.hidden])
        for name in [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didMiniaturizeNotification,
                     NSWindow.didDeminiaturizeNotification, NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                     NSApplication.didHideNotification, NSApplication.didUnhideNotification] {
            await desk.set(window, facts(.visible), name)
            #expect(presentation.activity == .visible, "\(name.rawValue)")
            await desk.set(window, facts(.hidden), name)
            #expect(presentation.activity == .hidden, "\(name.rawValue)")
        }
    }

    @Test("os dados valem pela janela mais ativa, e cada janela tem o próprio estado")
    func severalWindows() async {
        let (main, first) = desk.window()
        let (_, second) = desk.window(facts(.covered))
        #expect(first.activity == .focused && second.activity == .covered && desk.changes.count == 1)
        await desk.set(main, facts(.hidden), NSWindow.didMiniaturizeNotification)
        #expect(first.activity == .hidden && desk.changes.last?.overall == .covered)
    }

    @Test("a conversa vale pela janela mais ativa que a mostra; sem nenhuma, fica oculta")
    func threads() async {
        let id = SessionID(), other = SessionID(), a = UUID(), b = UUID()
        let (main, first) = desk.window()
        let (_, second) = desk.window(facts(.visible))
        desk.monitor.show(id, in: first, token: a)
        desk.monitor.show(id, in: second, token: b)
        desk.monitor.show(other, in: second, token: UUID())
        #expect(desk.changes.last?.threads == [other: .visible], "só o que mudou")
        await desk.set(main, facts(.hidden), NSWindow.didMiniaturizeNotification)
        #expect(desk.changes.last?.threads == [id: .visible])
        desk.monitor.hide(token: b)
        #expect(desk.changes.last?.threads == [id: .hidden])
        desk.monitor.hide(token: a)
        desk.monitor.show(id, in: second, token: b)
        #expect(desk.changes.last?.threads == [id: .visible])
    }

    @Test("fechar tira os observadores da janela; reabrir a mesma janela volta a observar")
    func closing() async {
        let (window, presentation) = desk.window()
        let observers = desk.monitor.windowObservers
        #expect(observers > 0)
        // Durante o aviso de fechamento, a janela ainda diz que está aberta.
        desk.center.post(name: NSWindow.willCloseNotification, object: window)
        while desk.monitor.isEvaluationPending { await Task.yield() }
        #expect(presentation.activity == .hidden && desk.changes.last?.overall == .hidden)
        #expect(desk.monitor.windowObservers == 0)
        await desk.set(window, facts(.focused), NSWindow.didBecomeKeyNotification)
        #expect(presentation.activity == .focused && desk.monitor.windowObservers == observers)
        desk.monitor.detach(presentation)
        #expect(desk.monitor.windowObservers == 0)
    }

    @Test("a folha ou o popover em foco conta para a janela dona")
    func sheets() {
        let owner = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        let panel = NSPanel(contentRect: .zero, styleMask: [.borderless], backing: .buffered, defer: true)
        owner.isReleasedWhenClosed = false
        panel.isReleasedWhenClosed = false
        #expect(!WindowActivityMonitor.isInUse(owner, key: panel) && !WindowActivityMonitor.isInUse(owner, key: nil))
        #expect(WindowActivityMonitor.isInUse(owner, key: owner))
        #expect(WindowActivityMonitor.isInUse(owner, key: panel, owner: { $0 === panel ? owner : nil }))
    }

    @Test("nos testes, o estado é fixo; simular outro chega a sessões, comandos e terminais")
    func modelFollows() async throws {
        let model = await TestModel.make()
        let presentation = WindowPresentation()
        let window = NSWindow(contentRect: .zero, styleMask: [.titled], backing: .buffered, defer: true)
        window.isReleasedWhenClosed = false
        model.windows.attach(window, presentation)
        model.windows.evaluate()
        #expect(presentation.activity == .focused && model.sessions.activity == .focused)
        #expect(model.windows.windowObservers == 0)
        for activity in [WindowActivity.hidden, .covered, .visible] {
            model.windows.simulate(activity)
            #expect(presentation.activity == activity)
            #expect(model.sessions.activity == activity && model.shellCommands.activity == activity && model.terminals.activity == activity)
        }
    }
}
