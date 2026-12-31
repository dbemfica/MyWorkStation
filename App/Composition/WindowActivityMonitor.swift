import AppKit
import SwiftUI
import Domain
import Application

/// Estado da janela para as telas dela. Relógios e efeitos leem daqui; mudar de estado não refaz mais nada.
@MainActor
@Observable
final class WindowPresentation {
    /// Intervalos do estado atual.
    private(set) var pace = RefreshPace(.focused)
    /// Só muda ao entrar e sair do foco.
    private(set) var animates = true
    /// Lido sem observar.
    @ObservationIgnored private(set) var activity = WindowActivity.focused
    @ObservationIgnored private var settledAt = ContinuousClock.now

    /// Pode surgir ou deslizar agora. Falso também no instante da volta ao foco: o que chegou antes aparece direto.
    /// Lido sem observar, para a troca de foco não refazer as listas.
    var moves: Bool { activity == .focused && ContinuousClock.now >= settledAt }

    /// Devolve `true` quando a janela voltou ao foco.
    fileprivate func apply(_ new: WindowActivity) -> Bool {
        guard new != activity else { return false }
        activity = new
        pace = RefreshPace(new)
        if animates != pace.animates { animates = pace.animates }
        if new == .focused { settledAt = .now + .milliseconds(100) }
        return new == .focused
    }
}

extension EnvironmentValues {
    /// Janela onde a tela está; sem ela, vale o ritmo de uma janela em foco.
    @Entry var windowPresentation: WindowPresentation?
}

/// Acompanha as janelas de conteúdo pelos avisos do AppKit, sem consulta periódica, e diz quanto cada uma está à vista.
@MainActor
final class WindowActivityMonitor {
    /// O estado mais ativo entre as janelas e o das conversas que mudaram de estado.
    var onChange: ((WindowActivity, [SessionID: WindowActivity]) -> Void)?

    private final class Entry {
        weak var window: NSWindow?
        weak var presentation: WindowPresentation?
        /// Recebeu o aviso de fechamento. Nele, a janela ainda diz que está aberta.
        var isClosed = false
        /// Já saiu da tela depois de fechar: se aparecer aberta de novo, voltou.
        var isGone = false
        var observers: [any NSObjectProtocol] = []

        init(_ window: NSWindow, _ presentation: WindowPresentation) {
            self.window = window
            self.presentation = presentation
        }
    }

    private struct Thread {
        let session: SessionID
        weak var presentation: WindowPresentation?
        let onResume: () -> Void
    }

    private static let windowNames = [NSWindow.didChangeOcclusionStateNotification, NSWindow.didMiniaturizeNotification,
                                      NSWindow.didDeminiaturizeNotification, NSWindow.willCloseNotification]
    /// Valem para o app todo: a janela em foco pode ser uma folha, e uma janela fechada pode voltar.
    private static let sharedNames = [NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification,
                                      NSApplication.didBecomeActiveNotification, NSApplication.didResignActiveNotification,
                                      NSApplication.didHideNotification, NSApplication.didUnhideNotification]

    private let center: NotificationCenter
    private let facts: @MainActor (NSWindow) -> WindowFacts
    /// Estado fixo, sem observar nada: nos testes de interface a janela nunca aparece.
    private var fixed: WindowActivity?
    private var entries: [ObjectIdentifier: Entry] = [:]
    private var threads: [UUID: Thread] = [:]
    private var sharedObservers: [any NSObjectProtocol] = []
    private var overall: WindowActivity?
    private var shown: [SessionID: WindowActivity] = [:]
    private(set) var isEvaluationPending = false

    init(fixed: WindowActivity? = nil, center: NotificationCenter = .default,
         facts: @escaping @MainActor (NSWindow) -> WindowFacts = WindowActivityMonitor.facts) {
        self.fixed = fixed
        self.center = center
        self.facts = facts
    }

    /// Observadores presos a janelas; usado pelos testes.
    var windowObservers: Int { entries.values.reduce(0) { $0 + $1.observers.count } }

    // MARK: Registro

    func attach(_ window: NSWindow, _ presentation: WindowPresentation) {
        let key = ObjectIdentifier(presentation)
        if let entry = entries[key], entry.window === window { return }
        detach(presentation)
        let entry = Entry(window, presentation)
        entries[key] = entry
        if fixed == nil {
            observe(entry)
            if sharedObservers.isEmpty {
                sharedObservers = Self.sharedNames.map { observe($0, of: nil) }
            }
        }
        schedule()
    }

    func detach(_ presentation: WindowPresentation) {
        guard let entry = entries.removeValue(forKey: ObjectIdentifier(presentation)) else { return }
        stopObserving(entry)
        schedule()
    }

    /// A conversa está montada numa tela da janela. `token` identifica a tela, e `onResume` roda quando a janela volta ao
    /// foco, com os dados já na conversa e antes de ela ser desenhada.
    func show(_ session: SessionID, in presentation: WindowPresentation, token: UUID, onResume: @escaping () -> Void = {}) {
        threads[token] = Thread(session: session, presentation: presentation, onResume: onResume)
        apply()
    }

    func hide(token: UUID) {
        guard threads.removeValue(forKey: token) != nil else { return }
        apply()
    }

    /// Troca o estado fixo dos testes.
    func simulate(_ activity: WindowActivity) {
        fixed = activity
        evaluate()
    }

    // MARK: Observação

    private func observe(_ entry: Entry) {
        guard let window = entry.window else { return }
        entry.observers = Self.windowNames.map { observe($0, of: window) }
    }

    private func observe(_ name: Notification.Name, of window: NSWindow?) -> any NSObjectProtocol {
        center.addObserver(forName: name, object: window, queue: nil) { [weak self] notification in
            // O AppKit avisa na thread principal.
            let name = notification.name, window = (notification.object as AnyObject?).map(ObjectIdentifier.init)
            MainActor.assumeIsolated {
                if name == NSWindow.willCloseNotification { self?.windowClosed(window) }
                if name == NSWindow.didBecomeKeyNotification { self?.windowReopened(window) }
                self?.schedule()
            }
        }
    }

    private func stopObserving(_ entry: Entry) {
        for observer in entry.observers { center.removeObserver(observer) }
        entry.observers = []
    }

    private func windowClosed(_ window: ObjectIdentifier?) {
        for entry in entries.values where !entry.isClosed && entry.window.map(ObjectIdentifier.init) == window {
            entry.isClosed = true
            entry.isGone = false
            stopObserving(entry)
        }
    }

    private func windowReopened(_ window: ObjectIdentifier?) {
        for entry in entries.values where entry.isClosed && entry.window.map(ObjectIdentifier.init) == window { reopen(entry) }
    }

    private func reopen(_ entry: Entry) {
        entry.isClosed = false
        observe(entry)
    }

    /// Junta os avisos de um mesmo gesto: trocar de janela em foco avisa a saída antes da entrada.
    private func schedule() {
        guard !isEvaluationPending else { return }
        isEvaluationPending = true
        Task { [weak self] in
            guard let self, isEvaluationPending else { return }
            evaluate()
        }
    }

    // MARK: Estado

    /// Lê o estado atual de cada janela e distribui o que mudou.
    func evaluate() {
        isEvaluationPending = false
        var resumed: Set<ObjectIdentifier> = []
        for (key, entry) in entries {
            guard let window = entry.window, let presentation = entry.presentation else {
                stopObserving(entry)
                entries[key] = nil
                continue
            }
            if let fixed {
                if presentation.apply(fixed) { resumed.insert(key) }
                continue
            }
            let facts = facts(window)
            if entry.isClosed {
                if !facts.isOpen { entry.isGone = true } else if entry.isGone { reopen(entry) }
            }
            if presentation.apply(entry.isClosed ? .hidden : WindowActivity(facts)) { resumed.insert(key) }
        }
        apply()
        for thread in threads.values where thread.presentation.map({ resumed.contains(ObjectIdentifier($0)) }) == true { thread.onResume() }
    }

    private func apply() {
        let activities = entries.values.compactMap { $0.presentation?.activity }
        // Antes da primeira janela, o app ainda está abrindo: nada muda.
        let new = fixed ?? activities.max() ?? (overall == nil ? nil : .hidden)
        var now: [SessionID: WindowActivity] = [:]
        threads = threads.filter { $0.value.presentation != nil }
        for thread in threads.values {
            let activity = thread.presentation?.activity ?? .hidden
            now[thread.session] = max(now[thread.session] ?? .hidden, activity)
        }
        var changed = now.filter { shown[$0.key] != $0.value }
        // Saiu de todas as telas.
        for (session, activity) in shown where now[session] == nil && activity != .hidden { changed[session] = .hidden }
        shown = now
        guard let new, new != overall || !changed.isEmpty else { return }
        overall = new
        onChange?(new, changed)
    }

    // MARK: AppKit

    static func facts(_ window: NSWindow) -> WindowFacts {
        WindowFacts(isAppHidden: NSApplication.shared.isHidden, isAppActive: NSApplication.shared.isActive,
                    isMiniaturized: window.isMiniaturized, isOpen: window.isVisible,
                    isUnoccluded: window.occlusionState.contains(.visible),
                    isKey: isInUse(window, key: NSApplication.shared.keyWindow))
    }

    /// A folha, ou o popover, em foco conta para a janela que a apresentou.
    static func isInUse(_ window: NSWindow, key: NSWindow?, owner: (NSWindow) -> NSWindow? = { $0.sheetParent ?? $0.parent }) -> Bool {
        var current = key
        while let candidate = current {
            if candidate === window { return true }
            current = owner(candidate)
        }
        return false
    }
}

// MARK: Registro das telas

/// Liga a janela que contém a tela ao acompanhamento e entrega o estado dela às telas de dentro.
struct WindowActivityScope: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var presentation = WindowPresentation()

    func body(content: Content) -> some View {
        content
            .environment(\.windowPresentation, presentation)
            .background(WindowReader(monitor: model.windows, presentation: presentation).accessibilityHidden(true))
    }
}

/// Registra a conversa enquanto a tela dela está montada.
struct ThreadPresence: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.windowPresentation) private var presentation
    @State private var token = UUID()
    let session: SessionID
    let onResume: () -> Void

    func body(content: Content) -> some View {
        content
            .onAppear { show(session) }
            .onChange(of: session) { show($1) }
            .onDisappear { model.windows.hide(token: token) }
    }

    private func show(_ session: SessionID) {
        if let presentation { model.windows.show(session, in: presentation, token: token, onResume: onResume) }
    }
}

/// Mantém a consulta periódica no ritmo da janela enquanto a tela está montada. `nil` não consulta nada.
struct UsesRound: ViewModifier {
    @Environment(\.windowPresentation) private var presentation
    @State private var use = RoundUse()
    let round: PeriodicRound?

    func body(content: Content) -> some View {
        content
            .onAppear { use.set(round, presentation) }
            .onChange(of: presentation?.pace) { use.set(round, presentation) }
            .onChange(of: round.map(ObjectIdentifier.init)) { use.set(round, presentation) }
            .onDisappear { use.set(nil, presentation) }
    }
}

@MainActor
private final class RoundUse {
    private let token = UUID()
    private var round: PeriodicRound?

    func set(_ new: PeriodicRound?, _ presentation: WindowPresentation?) {
        if new !== round { round?.release(token) }
        round = new
        new?.use(by: token, presentation?.activity ?? .focused)
    }
}

private struct WindowReader: NSViewRepresentable {
    let monitor: WindowActivityMonitor
    let presentation: WindowPresentation

    final class Reader: NSView {
        var onWindow: ((NSWindow?) -> Void)?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            onWindow?(window)
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    func makeNSView(context: Context) -> Reader {
        let view = Reader()
        view.onWindow = { [monitor, presentation] window in
            if let window { monitor.attach(window, presentation) } else { monitor.detach(presentation) }
        }
        return view
    }

    func updateNSView(_ view: Reader, context: Context) {}
}
