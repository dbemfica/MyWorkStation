import Foundation
import Observation
import Domain

// MARK: Portas

/// Abre um shell num pseudo-terminal.
public protocol TerminalPort: Sendable {
    func start(directory: String, shell: String, columns: Int, rows: Int) async throws -> any TerminalProcess
}

/// Shell em execução. `output` termina quando o processo sai.
public protocol TerminalProcess: Sendable {
    var output: AsyncStream<String> { get }
    func write(_ text: String) async
    func resize(columns: Int, rows: Int) async
    func terminate() async
}

/// Janela do Mac que pode ser capturada.
public struct CapturableWindow: Hashable, Sendable, Identifiable {
    public var id: UInt32
    public var appName: String
    public var title: String

    public init(id: UInt32, appName: String, title: String) {
        self.id = id
        self.appName = appName
        self.title = title
    }

    public var displayName: String { title.isEmpty ? appName : "\(appName) — \(title)" }
}

public struct WindowCapture: Sendable {
    public var png: Data
    public var window: CapturableWindow
    /// Texto lido pela API de acessibilidade (vazio sem permissão).
    public var accessibilityText: String

    public init(png: Data, window: CapturableWindow, accessibilityText: String) {
        self.png = png
        self.window = window
        self.accessibilityText = accessibilityText
    }
}

/// Captura de janelas (ScreenCaptureKit e acessibilidade). As permissões são pedidas na primeira captura.
public protocol WindowCapturePort: Sendable {
    func windows() async throws -> [CapturableWindow]
    func capture(_ window: CapturableWindow) async throws -> WindowCapture
}

public struct DeviceTarget: Hashable, Sendable, Identifiable {
    public enum Platform: String, Hashable, Sendable { case iOSSimulator, androidEmulator }
    public var id: String
    public var name: String
    public var platform: Platform
    public var isRunning: Bool

    public init(id: String, name: String, platform: Platform, isRunning: Bool) {
        self.id = id
        self.name = name
        self.platform = platform
        self.isRunning = isRunning
    }
}

/// Simuladores iOS (`xcrun simctl`) e emuladores Android (`adb`).
public protocol DevicePort: Sendable {
    func devices() async throws -> [DeviceTarget]
    /// PNG da tela atual.
    func screenshot(_ device: DeviceTarget) async throws -> Data
}

// MARK: Painel por sessão

/// Abas, largura e recolhimento do painel direito, lembrados por sessão.
@MainActor
@Observable
public final class SidePanelController {
    public private(set) var states: [SessionID: SidePanelState] = [:]
    @ObservationIgnored public var onChange: (() -> Void)?

    public init() {}

    public func state(for id: SessionID) -> SidePanelState { states[id] ?? SidePanelState() }

    public func open(_ tab: SidePanelTab, in id: SessionID) { mutate(id) { $0.open(tab) } }
    public func select(_ tab: SidePanelTab, in id: SessionID) { mutate(id) { $0.select(tab) } }
    public func close(_ tab: SidePanelTab, in id: SessionID) { mutate(id) { $0.close(tab) } }
    public func toggleCollapsed(in id: SessionID) { mutate(id) { $0.toggleCollapsed() } }
    public func setWidth(_ width: Double, in id: SessionID) { mutate(id) { $0.setWidth(width) } }

    /// Abre `other` como chat lateral da sessão `id`.
    public func openSession(_ other: SessionID, beside id: SessionID) {
        guard other != id else { return }
        open(.session(other), in: id)
    }

    /// Apagar uma sessão fecha o painel dela e as abas que apontam para ela.
    public func sessionRemoved(_ removed: SessionID) {
        states[removed] = nil
        for key in states.keys { states[key]?.removeTabs(for: removed) }
        onChange?()
    }

    /// Formato persistido nas preferências: chave é o UUID da sessão.
    public var persisted: [String: SidePanelState] {
        Dictionary(uniqueKeysWithValues: states.map { ($0.key.rawValue.uuidString, $0.value) })
    }

    public func restore(_ saved: [String: SidePanelState]) {
        states = Dictionary(uniqueKeysWithValues: saved.compactMap { key, value in
            UUID(uuidString: key).map { (SessionID($0), value) }
        })
    }

    private func mutate(_ id: SessionID, _ body: (inout SidePanelState) -> Void) {
        var state = self.state(for: id)
        body(&state)
        guard states[id] != state else { return }
        states[id] = state
        onChange?()
    }
}

// MARK: Terminal

/// Um terminal por sessão. Fechar a aba não encerra o shell: o scrollback volta ao reabrir.
@MainActor
@Observable
public final class TerminalsController {
    /// Terminal de uma sessão. A saída espera no lote e entra no texto no máximo uma vez por intervalo.
    @MainActor
    @Observable
    final class Entry {
        var process: (any TerminalProcess)?
        var error: AppText?
        /// Cresce a cada mudança do texto.
        private(set) var revision = 0
        @ObservationIgnored var generation = 0
        @ObservationIgnored private var scrollback = TerminalScrollback()
        @ObservationIgnored private var pending = ""
        @ObservationIgnored private var pendingEvents = 0
        /// Trechos recebidos do shell; usado pelos testes.
        @ObservationIgnored private(set) var received = 0
        /// Parte da saída já está em `scrollback` e a tela ainda não sabe.
        @ObservationIgnored private var hasUnshown = false
        @ObservationIgnored private var batch: PacedBatch?
        /// O que a tela lê numa revisão. Texto e linhas descartadas ficam juntos: a saída pode entrar em `scrollback` antes de aparecer.
        @ObservationIgnored private var known: (revision: Int, text: String, droppedLines: Int)?

        /// Limites do que espera sem processamento. Ao chegar a um deles, a saída entra em `scrollback`, sem ir à tela.
        private static let byteLimit = 256 * 1024
        private static let eventLimit = 512

        init(scheduler: any PaceScheduler, interval: Duration?) {
            batch = PacedBatch(scheduler: scheduler, interval: interval) { [weak self] in self?.show() }
        }

        /// Montado só quando a tela lê, uma vez por revisão.
        private var shown: (revision: Int, text: String, droppedLines: Int) {
            if let known, known.revision == revision { return known }
            let shown = (revision, scrollback.text, scrollback.droppedLines)
            known = shown
            return shown
        }

        var text: String { shown.text }
        /// Muda junto com o texto.
        var droppedLines: Int { shown.droppedLines }

        /// O primeiro trecho aparece na hora; os seguintes esperam o intervalo.
        func receive(_ chunk: String) {
            pending += chunk
            pendingEvents += 1
            received += 1
            if pending.utf8.count >= Self.byteLimit || pendingEvents >= Self.eventLimit { absorb() }
            batch?.note()
        }

        func setInterval(_ interval: Duration?, catchesUp: Bool) {
            if catchesUp { batch?.flush() }
            batch?.setInterval(interval)
        }

        private func absorb() {
            guard !pending.isEmpty else { return }
            // A tela pode ainda não ter lido esta revisão: guarda o que ela mostraria.
            _ = shown
            scrollback.append(pending)
            pending = ""
            pendingEvents = 0
            hasUnshown = true
        }

        private func show() {
            absorb()
            guard hasUnshown else { return }
            hasUnshown = false
            revision += 1
        }

        func flush() {
            batch?.settle()
            show()
        }

        func dropPending() {
            batch?.cancel()
            pending = ""
            pendingEvents = 0
            show()
        }

        func clear() {
            // Passa pelo processamento antes de limpar: o lote pode terminar no meio de um escape.
            flush()
            scrollback.clear()
            revision += 1
        }
    }

    private var entries: [SessionID: Entry] = [:]
    @ObservationIgnored private let port: any TerminalPort
    @ObservationIgnored private let shell: String
    @ObservationIgnored private let outputInterval: Duration
    @ObservationIgnored private let scheduler: any PaceScheduler
    @ObservationIgnored public private(set) var activity = WindowActivity.focused

    /// - Parameter outputInterval: vale com uma janela em foco; nos outros estados, vale `RefreshPace`.
    public init(port: any TerminalPort, shell: String, outputInterval: Duration = .milliseconds(50),
                scheduler: any PaceScheduler = SystemPaceScheduler.shared) {
        self.scheduler = scheduler
        self.port = port
        self.shell = shell
        self.outputInterval = outputInterval
    }

    private var interval: Duration? { activity == .focused ? outputInterval : RefreshPace(activity).terminal }

    /// Troca o ritmo da saída na tela, sem tocar nos processos.
    public func setActivity(_ new: WindowActivity) {
        guard new != activity else { return }
        let catchesUp = new.catchesUp(from: activity)
        activity = new
        for entry in entries.values { entry.setInterval(interval, catchesUp: catchesUp) }
    }

    func received(_ id: SessionID) -> Int { entries[id]?.received ?? 0 }

    /// Shell do usuário (`$SHELL`), com `/bin/zsh` como padrão do macOS.
    public static func userShell(_ environment: [String: String] = ProcessInfo.processInfo.environment) -> String {
        environment["SHELL"].flatMap { $0.isEmpty ? nil : $0 } ?? "/bin/zsh"
    }

    public func text(_ id: SessionID) -> String { entries[id]?.text ?? "" }
    /// Linhas que já saíram do início do texto pelo limite do terminal.
    public func droppedLines(_ id: SessionID) -> Int { entries[id]?.droppedLines ?? 0 }
    /// Muda junto com o texto e é barata de comparar.
    public func revision(_ id: SessionID) -> Int { entries[id]?.revision ?? 0 }
    public func isRunning(_ id: SessionID) -> Bool { entries[id]?.process != nil }
    public func error(_ id: SessionID) -> AppText? { entries[id]?.error }

    public func start(_ id: SessionID, directory: String, columns: Int = 100, rows: Int = 30) async {
        guard !isRunning(id) else { return }
        let entry = entries[id] ?? Entry(scheduler: scheduler, interval: interval)
        if entries[id] == nil { entries[id] = entry }
        entry.error = nil
        entry.generation += 1
        let generation = entry.generation
        do {
            let process = try await port.start(directory: directory, shell: shell, columns: columns, rows: rows)
            guard entries[id] === entry, entry.generation == generation else { await process.terminate(); return }
            entry.process = process
            Task { [weak entry] in
                for await chunk in process.output {
                    guard let entry, entry.generation == generation else { return }
                    entry.receive(chunk)
                }
                guard let entry, entry.generation == generation else { return }
                entry.receive("\n[processo encerrado]\n")
                entry.flush()
                entry.process = nil
            }
        } catch {
            entry.error = (error as? NormalizedError)?.shownMessage ?? .diagnostic(error.localizedDescription)
        }
    }

    public func send(_ id: SessionID, _ text: String) async {
        await entries[id]?.process?.write(text)
    }

    public func resize(_ id: SessionID, columns: Int, rows: Int) async {
        await entries[id]?.process?.resize(columns: columns, rows: rows)
    }

    public func clear(_ id: SessionID) { entries[id]?.clear() }

    public func restart(_ id: SessionID, directory: String) async {
        await stop(id)
        await start(id, directory: directory)
    }

    public func stop(_ id: SessionID) async {
        guard let entry = entries[id], let process = entry.process else { return }
        entry.generation += 1
        entry.dropPending()
        entry.process = nil
        await process.terminate()
    }

    /// Encerra o shell de uma sessão apagada.
    public func sessionRemoved(_ id: SessionID) async {
        await stop(id)
        entries[id] = nil
    }

    // Ajudas para testes determinísticos.
    public func waitForOutput(_ id: SessionID, containing text: String) async {
        for _ in 0..<1000 where !self.text(id).contains(text) { await Task.yield() }
    }

    public func waitUntilStopped(_ id: SessionID) async {
        for _ in 0..<1000 where isRunning(id) { await Task.yield() }
    }
}

// MARK: Captura

/// Leva capturas de janela e telas de dispositivo para o rascunho da sessão.
@MainActor
public final class CaptureController {
    public typealias ImageImporter = @MainActor (Data, String) throws -> Attachment

    private let sessions: SessionsController
    private let windowPort: any WindowCapturePort
    private let devicePort: any DevicePort
    private let importImage: ImageImporter

    public init(sessions: SessionsController, windows: any WindowCapturePort, devices: any DevicePort,
                importImage: @escaping ImageImporter) {
        self.sessions = sessions
        self.windowPort = windows
        self.devicePort = devices
        self.importImage = importImage
    }

    public func windows() async throws -> [CapturableWindow] { try await windowPort.windows() }
    public func devices() async throws -> [DeviceTarget] { try await devicePort.devices() }
    public func screenshot(_ device: DeviceTarget) async throws -> Data { try await devicePort.screenshot(device) }

    /// Anexa a janela como imagem e o texto de acessibilidade como nota. Devolve a mensagem de erro, se houver.
    public func attachWindow(_ window: CapturableWindow, to id: SessionID) async -> AppText? {
        do {
            let capture = try await windowPort.capture(window)
            if let error = try attach(capture.png, name: capture.window.displayName, to: id) { return error }
            let text = capture.accessibilityText.trimmingCharacters(in: .whitespacesAndNewlines)
            let scope = ["App: \(capture.window.appName)", "Título: \(capture.window.title)", text.isEmpty ? nil : text]
                .compactMap { $0 }.joined(separator: "\n")
            sessions.addContext(id, ContextItem(kind: .note, source: nil, title: "Janela: \(capture.window.displayName)",
                                                externalID: nil, scope: scope))
            return nil
        } catch {
            return Self.describe(error)
        }
    }

    public func attachDevice(_ device: DeviceTarget, to id: SessionID) async -> AppText? {
        do {
            let png = try await devicePort.screenshot(device)
            return try attach(png, name: "Tela de \(device.name)", to: id)
        } catch {
            return Self.describe(error)
        }
    }

    public func attachImage(_ png: Data, name: AppText, to id: SessionID) -> AppText? {
        do { return try attach(png, name: name, to: id) } catch { return Self.describe(error) }
    }

    private func attach(_ png: Data, name: String, to id: SessionID) throws -> AppText? {
        try attach(png, name: .verbatim(name), to: id)
    }

    private func attach(_ png: Data, name: AppText, to id: SessionID) throws -> AppText? {
        let attachment = try importImage(png, name.source).named(name)
        return sessions.addAttachment(id, attachment)?.message
    }

    static func describe(_ error: Error) -> AppText {
        if let normalized = error as? NormalizedError {
            return normalized.shownText
        }
        return .diagnostic(error.localizedDescription)
    }
}
