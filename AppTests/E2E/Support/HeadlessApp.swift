import AppKit
import SwiftUI
import Testing
import Domain
import Application

/// Tela real do app (`RootView` + `AppModel` simulado) montada dentro do processo de teste, numa janela que
/// nunca é mostrada. As interações usam ações de acessibilidade e `NSEvent` entregue direto à view: nada passa
/// pelo mouse, teclado, foco ou área de transferência do Mac, que segue livre para uso.
@MainActor
final class HeadlessApp {
    let model: AppModel
    let window: OffscreenWindow
    private let folder: URL

    /// Monta o app, executa o teste e confere, ao final, que nada apareceu na tela.
    static func run(size: CGSize = CGSize(width: 1280, height: 820), git: (any LocalGitPort)? = nil, simulatedAzure: Bool = false,
                    agents: [any WorkstationConnector] = [],
                    language: InterfaceLanguage = .system, _ body: (HeadlessApp) async throws -> Void) async throws {
        let app = HeadlessApp(size: size, git: git, simulatedAzure: simulatedAzure, agents: agents)
        app.model.setInterfaceLanguage(language)
        await app.model.start()
        do {
            try await body(app)
        } catch {
            app.expectInvisible()
            app.close()
            throw error
        }
        app.expectInvisible()
        app.close()
    }

    private init(size: CGSize, git: (any LocalGitPort)?, simulatedAzure: Bool, agents: [any WorkstationConnector]) {
        let application = NSApplication.shared
        application.setActivationPolicy(.prohibited)
        // O SwiftUI só monta a árvore de acessibilidade quando há um cliente; isto a liga só neste processo.
        application.accessibilitySetValue(true, forAttribute: NSAccessibility.Attribute(rawValue: "AXEnhancedUserInterface"))
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-e2e-\(UUID().uuidString)")
        model = AppModel(options: LaunchOptions(uiTesting: true, simulated: true, storeDirectory: folder, git: git, simulatedAzure: simulatedAzure, agents: agents))
        window = OffscreenWindow(contentRect: NSRect(origin: OffscreenWindow.origin, size: size),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: RootView().environment(model).preferredColorScheme(.dark))
        window.contentView?.layoutSubtreeIfNeeded()
    }

    private func close() {
        for sheet in window.heldSheets { window.endSheet(sheet) }
        window.contentView = nil
        window.close()
        try? FileManager.default.removeItem(at: folder)
    }

    /// Janelas deste processo que cruzam alguma tela, ou app ativo, reprovam o teste.
    func expectInvisible(sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(!NSApp.isActive, "o teste não pode ativar o app", sourceLocation: sourceLocation)
        #expect(Self.windowsOnScreen().isEmpty, "o teste não pode mostrar janelas", sourceLocation: sourceLocation)
    }

    static func windowsOnScreen() -> [String] {
        NSApp.windows.filter { window in
            window.isVisible && window.alphaValue > 0 && NSScreen.screens.contains { $0.frame.intersects(window.frame) }
        }.map { "\(Swift.type(of: $0)) \($0.frame)" }
    }

    // MARK: Busca

    /// Elementos da janela e das folhas abertas, de cima para baixo na árvore.
    var elements: [Element] {
        var found: [Element] = []
        for root in ([window] + window.heldSheets).compactMap(\.contentView) { Element(root).collect(into: &found) }
        return found
    }

    func first(_ match: (Element) -> Bool) -> Element? { elements.first(where: match) }

    func button(_ label: String) -> Element? { first { $0.isButton && $0.label == label } }

    func element(id: String) -> Element? { first { $0.identifier == id } }

    func text(containing text: String) -> Element? { first { $0.label.contains(text) || $0.value.contains(text) } }

    // MARK: Espera

    /// Espera a condição, deixando o SwiftUI e as tarefas avançarem. Falha com a árvore atual se o prazo vencer.
    @discardableResult
    func wait<T>(_ what: String, timeout: Duration = .seconds(15), sourceLocation: SourceLocation = #_sourceLocation,
                 for condition: () -> T?) async throws -> T {
        let clock = ContinuousClock()
        let deadline = clock.now + timeout
        while true {
            window.contentView?.layoutSubtreeIfNeeded()
            if let value = condition() { return value }
            guard clock.now < deadline else { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        Issue.record("Não aconteceu a tempo: \(what)\n\(tree)", sourceLocation: sourceLocation)
        throw HeadlessTimeout()
    }

    func waitUntil(_ what: String, timeout: Duration = .seconds(15), sourceLocation: SourceLocation = #_sourceLocation,
                   _ condition: () -> Bool) async throws {
        try await wait(what, timeout: timeout, sourceLocation: sourceLocation) { condition() ? true : nil }
    }

    // MARK: Ações

    func press(_ label: String, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let button = try await wait("botão “\(label)” habilitado", sourceLocation: sourceLocation) {
            self.button(label).flatMap { $0.isEnabled ? $0 : nil }
        }
        #expect(button.press(), "“\(label)” não aceitou a ação", sourceLocation: sourceLocation)
    }

    func connect(_ connector: String) async throws {
        try await press("Configurações")
        try await press("Conectar \(connector)")
        let id = try #require(model.connectors.descriptors.first { $0.displayName == connector }?.id)
        try await waitUntil("\(connector) conectado") { model.connectors.states[id]?.isEstablished == true }
        if model.composition.runtime(for: id) != nil {
            try await waitUntil("modelos de \(connector)") { model.sessions.catalog.contains { $0.providerID == id } }
        }
    }

    /// Editor do compositor da sessão aberta.
    var composer: SubmitTextView? { window.contentView.flatMap { Self.view(SubmitTextView.self, in: $0) } }

    /// Insere o texto no editor como a digitação faz, sem passar pelo teclado do sistema.
    func type(_ text: String) async throws {
        let composer = try await wait("compositor") { self.composer }
        composer.insertText(text, replacementRange: composer.selectedRange())
    }

    func key(_ key: TestKey, _ flags: NSEvent.ModifierFlags = []) async throws {
        let composer = try await wait("compositor") { self.composer }
        window.makeFirstResponder(composer)
        composer.keyDown(with: key.event(flags, window: window))
    }

    /// Entrega letras à view em foco desta janela, sem publicar eventos no sistema.
    func pressLetters(_ letters: String) {
        for letter in letters.map(String.init) {
            guard let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                                               windowNumber: window.windowNumber, context: nil, characters: letter,
                                               charactersIgnoringModifiers: letter, isARepeat: false, keyCode: 0) else { continue }
            window.firstResponder?.keyDown(with: event)
        }
    }

    /// Escreve num campo de uma linha pelo editor dele; `submit` equivale a Enter no campo.
    func fill(_ id: String, _ text: String, submit: Bool = false, sourceLocation: SourceLocation = #_sourceLocation) async throws {
        let field = try await wait("campo \(id)", sourceLocation: sourceLocation) {
            self.element(id: id).flatMap { ($0.object as? NSCell)?.controlView as? NSTextField ?? $0.object as? NSTextField }
        }
        #expect(field.window?.makeFirstResponder(field) == true, "\(id) não aceitou edição", sourceLocation: sourceLocation)
        let editor = try #require(field.currentEditor() as? NSTextView, sourceLocation: sourceLocation)
        editor.insertText(text, replacementRange: NSRange(location: 0, length: (editor.string as NSString).length))
        if submit { editor.doCommand(by: #selector(NSResponder.insertNewline(_:))) }
    }

    static func view<V: NSView>(_ type: V.Type, in root: NSView) -> V? {
        if let view = root as? V { return view }
        for child in root.subviews { if let found = view(type, in: child) { return found } }
        return nil
    }

    /// Imagem da janela, com as folhas abertas desenhadas por cima. É lida da própria view: nada vai para a tela.
    func snapshot(scale: CGFloat = 2) throws -> Data {
        let content = try #require(window.contentView)
        let size = content.bounds.size
        let output = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale),
                                                   bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                   colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        output.size = size
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: output)
        for (index, view) in ([content] + window.heldSheets.compactMap(\.contentView)).enumerated() {
            // O fundo translúcido dos alertas do sistema sai branco fora da tela; no modo claro o texto continua legível.
            if index > 0, view.window?.className.contains("Alert") == true { view.window?.appearance = NSAppearance(named: .aqua) }
            view.layoutSubtreeIfNeeded()
            let area = view.bounds
            let image = try #require(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(area.width * scale), pixelsHigh: Int(area.height * scale),
                                                      bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                                      colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            image.size = area.size
            view.cacheDisplay(in: area, to: image)
            if index > 0 {
                NSColor.black.withAlphaComponent(0.45).setFill()
                NSRect(origin: .zero, size: size).fill(using: .sourceOver)
            }
            image.draw(in: NSRect(x: (size.width - area.width) / 2, y: (size.height - area.height) / 2, width: area.width, height: area.height))
        }
        return try #require(output.representation(using: .png, properties: [:]))
    }

    /// Árvore atual em texto, para diagnosticar falhas.
    var tree: String {
        elements.filter { !$0.label.isEmpty || !$0.value.isEmpty || !$0.identifier.isEmpty }
            .map(\.description).joined(separator: "\n")
    }
}

struct HeadlessTimeout: Error {}

/// Janela que nunca vai para a tela: fica fora dos monitores, ignora qualquer pedido para aparecer e guarda
/// folhas e alertas em vez de mostrá-los.
final class OffscreenWindow: NSWindow {
    static let origin = NSPoint(x: -20_000, y: -20_000)
    private(set) var heldSheets: [NSWindow] = []
    private var completions: [ObjectIdentifier: (NSApplication.ModalResponse) -> Void] = [:]

    /// O SwiftUI só apresenta folhas em janelas visíveis; esta diz que está, sem nunca ter ido para a tela.
    override var isVisible: Bool { true }
    override var sheets: [NSWindow] { heldSheets }
    override var attachedSheet: NSWindow? { heldSheets.first }

    override func beginSheet(_ sheetWindow: NSWindow, completionHandler handler: ((NSApplication.ModalResponse) -> Void)? = nil) {
        heldSheets.append(sheetWindow)
        completions[ObjectIdentifier(sheetWindow)] = handler
    }

    override func endSheet(_ sheetWindow: NSWindow) { endSheet(sheetWindow, returnCode: .stop) }

    override func endSheet(_ sheetWindow: NSWindow, returnCode: NSApplication.ModalResponse) {
        heldSheets.removeAll { $0 === sheetWindow }
        completions.removeValue(forKey: ObjectIdentifier(sheetWindow))?(returnCode)
    }

    override var canBecomeKey: Bool { true }
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    override func makeKeyAndOrderFront(_ sender: Any?) {}
    override func orderFront(_ sender: Any?) {}
    override func orderFrontRegardless() {}
}

/// Teclas usadas nos testes. O evento é entregue direto à view, nunca publicado no sistema.
enum TestKey {
    case enter, tab, escape, up, down

    private var code: UInt16 {
        switch self {
        case .enter: 36
        case .tab: 48
        case .escape: 53
        case .up: 126
        case .down: 125
        }
    }

    private var characters: String {
        switch self {
        case .enter: "\r"
        case .tab: "\t"
        case .escape: "\u{1B}"
        case .up: "\u{F700}"
        case .down: "\u{F701}"
        }
    }

    @MainActor
    func event(_ flags: NSEvent.ModifierFlags = [], window: NSWindow? = nil) -> NSEvent {
        NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window?.windowNumber ?? 0,
                         context: nil, characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code)!
    }
}

/// Elemento de acessibilidade lido no próprio processo.
@MainActor
struct Element: CustomStringConvertible {
    let object: NSObject

    init(_ object: NSObject) { self.object = object }

    /// Os nós do SwiftUI implementam os métodos sem declarar o protocolo; cada acesso confere o seletor antes.
    private func read<T>(_ selector: Selector, _ body: (any NSAccessibilityProtocol) -> T?) -> T? {
        guard object.responds(to: selector) else { return nil }
        return body(unsafeBitCast(object, to: (any NSAccessibilityProtocol).self))
    }

    /// No macOS 27 o SwiftUI devolve `NSAttributedString` onde o protocolo declara `String`, e a ponte automática
    /// derruba o processo. Lê o objeto sem converter e aceita os dois tipos.
    private func text(_ selector: Selector) -> String {
        guard object.responds(to: selector) else { return "" }
        switch object.perform(selector)?.takeUnretainedValue() {
        case let text as NSAttributedString: return text.string
        case let text as String: return text
        default: return ""
        }
    }

    var label: String {
        let label = text(#selector(NSAccessibilityProtocol.accessibilityLabel))
        return label.isEmpty ? text(#selector(NSAccessibilityProtocol.accessibilityTitle)) : label
    }
    var value: String {
        switch read(#selector(NSAccessibilityProtocol.accessibilityValue), { $0.accessibilityValue() }) {
        case let text as String: text
        case let text as NSAttributedString: text.string
        case let other?: "\(other)"
        case nil: ""
        }
    }
    var identifier: String { read(#selector(NSAccessibilityProtocol.accessibilityIdentifier)) { $0.accessibilityIdentifier() } ?? "" }
    var role: NSAccessibility.Role? { read(#selector(NSAccessibilityProtocol.accessibilityRole)) { $0.accessibilityRole() } }
    var frame: NSRect {
        guard object.responds(to: NSSelectorFromString("accessibilityFrame")) else { return .zero }
        return unsafeBitCast(object, to: (any NSAccessibilityElementProtocol).self).accessibilityFrame()
    }
    var isEnabled: Bool { read(#selector(NSAccessibilityProtocol.isAccessibilityEnabled)) { $0.isAccessibilityEnabled() } ?? true }
    var isButton: Bool { role == .button || role == .menuButton || role == .popUpButton }
    var children: [Element] {
        (read(#selector(NSAccessibilityProtocol.accessibilityChildren)) { $0.accessibilityChildren() } ?? [])
            .compactMap { ($0 as? NSObject).map(Element.init) }
    }

    func press() -> Bool { read(#selector(NSAccessibilityProtocol.accessibilityPerformPress)) { $0.accessibilityPerformPress() } ?? false }

    /// Ações oferecidas pelo VoiceOver além de pressionar.
    var actions: [NSAccessibilityCustomAction] {
        read(#selector(NSAccessibilityProtocol.accessibilityCustomActions)) { $0.accessibilityCustomActions() } ?? []
    }

    /// Todos os descendentes, incluindo o próprio elemento.
    var subtree: [Element] {
        var found: [Element] = []
        collect(into: &found)
        return found
    }

    func collect(into found: inout [Element], depth: Int = 0) {
        guard depth < 80 else { return }
        found.append(self)
        for child in children { child.collect(into: &found, depth: depth + 1) }
    }

    nonisolated var description: String {
        MainActor.assumeIsolated { "\(role?.rawValue ?? "?") “\(label)” valor=“\(value.prefix(80))” id=\(identifier) \(frame)" }
    }
}
