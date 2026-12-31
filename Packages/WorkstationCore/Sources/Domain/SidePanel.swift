import Foundation

// MARK: Painel direito

/// Aba do painel ao lado da conversa.
public enum SidePanelTab: Hashable, Sendable, Codable, Identifiable {
    case diff, files, terminal, browser, pullRequest, linkedItems, device
    /// Especificação do card em refinamento. Só é oferecida na sessão que tem um, fora de `tools`.
    case refinement
    /// Outra sessão (chat lateral, subagente ou sessão comum) aberta ao lado, só para leitura e envio rápido.
    case session(SessionID)

    /// Ferramentas oferecidas pelo botão +, na ordem do menu.
    public static let tools: [SidePanelTab] = [.diff, .files, .terminal, .browser, .pullRequest, .linkedItems, .device]

    public var id: String {
        switch self {
        case .diff: "diff"
        case .files: "files"
        case .terminal: "terminal"
        case .browser: "browser"
        case .pullRequest: "pullRequest"
        case .linkedItems: "linkedItems"
        case .device: "device"
        case .refinement: "refinement"
        case .session(let id): "session-\(id.rawValue.uuidString)"
        }
    }

    public var title: AppText {
        switch self {
        case .diff: AppText("domain.diff", "Diff")
        case .files: AppText("domain.files", "Arquivos")
        case .terminal: AppText("domain.terminal", "Terminal")
        case .browser: AppText("domain.browser", "Navegador")
        case .pullRequest: AppText("panel.pullRequest", "PR")
        case .linkedItems: AppText("domain.linkedItems", "Itens vinculados")
        case .device: AppText("domain.device", "Dispositivo")
        case .refinement: AppText("domain.refinement", "Refinamento")
        case .session: AppText("domain.sideChat", "Chat lateral")
        }
    }

    public var symbol: String {
        switch self {
        case .diff: "plusminus"
        case .files: "folder"
        case .terminal: "terminal"
        case .browser: "globe"
        case .pullRequest: "arrow.triangle.pull"
        case .linkedItems: "link"
        case .device: "iphone"
        case .refinement: "text.magnifyingglass"
        case .session: "bubble.left.and.bubble.right"
        }
    }
}

/// Abas, seleção, largura e recolhimento do painel direito de uma sessão.
public struct SidePanelState: Hashable, Sendable, Codable {
    public static let minWidth: Double = 280
    public static let maxWidth: Double = 900
    public static let defaultWidth: Double = 420

    public private(set) var tabs: [SidePanelTab] = []
    public private(set) var selected: SidePanelTab?
    public private(set) var width: Double = SidePanelState.defaultWidth
    public private(set) var isCollapsed = false

    public init() {}

    /// Há algo para mostrar e o painel não está recolhido.
    public var isVisible: Bool { !isCollapsed && selected != nil }

    public var addableTools: [SidePanelTab] { SidePanelTab.tools.filter { !tabs.contains($0) } }

    /// Abre (ou só seleciona) a aba e mostra o painel.
    public mutating func open(_ tab: SidePanelTab) {
        if !tabs.contains(tab) { tabs.append(tab) }
        selected = tab
        isCollapsed = false
    }

    public mutating func select(_ tab: SidePanelTab) {
        guard tabs.contains(tab) else { return }
        selected = tab
        isCollapsed = false
    }

    public mutating func close(_ tab: SidePanelTab) {
        guard let index = tabs.firstIndex(of: tab) else { return }
        tabs.remove(at: index)
        if selected == tab {
            selected = tabs.isEmpty ? nil : tabs[min(index, tabs.count - 1)]
        }
    }

    public mutating func toggleCollapsed() { isCollapsed.toggle() }

    public mutating func setWidth(_ value: Double) {
        width = Self.clamped(value)
    }

    public static func clamped(_ width: Double) -> Double { min(max(width, minWidth), maxWidth) }

    public mutating func removeTabs(for session: SessionID) { close(.session(session)) }
}

// MARK: Terminal

/// Texto acumulado do terminal, sem sequências de controle, com limite de linhas.
/// Guarda o estado de escape entre pedaços para sequências que chegam partidas.
public struct TerminalScrollback: Hashable, Sendable {
    private enum Escape: Hashable, Sendable { case none, start, csi, osc, oscEscape }

    /// Bytes guardados no total e numa só linha. Uma saída sem quebras é dividida em linhas deste tamanho.
    public static let byteLimit = 2 * 1024 * 1024
    public static let lineByteLimit = 16 * 1024

    public let maxLines: Int
    public private(set) var droppedLines = 0
    private var lines: [String] = [""]
    /// Bytes das linhas, com uma quebra por linha.
    private var bytes = 1
    private var escape: Escape = .none
    private var pendingCarriageReturn = false

    public init(maxLines: Int = 5000) {
        self.maxLines = max(1, maxLines)
    }

    public var text: String { lines.joined(separator: "\n") }

    public mutating func append(_ chunk: String) {
        for scalar in chunk.unicodeScalars { consume(scalar) }
        var extra = 0
        while lines.count - extra > maxLines || bytes > Self.byteLimit {
            bytes -= lines[extra].utf8.count + 1
            extra += 1
        }
        if extra > 0 {
            lines.removeFirst(extra)
            droppedLines += extra
        }
    }

    public mutating func clear() {
        lines = [""]
        bytes = 1
        droppedLines = 0
    }

    private mutating func startLine() {
        lines.append("")
        bytes += 1
    }

    private mutating func add(_ scalar: Unicode.Scalar) {
        let width = UTF8.width(scalar)
        if lines[lines.count - 1].utf8.count + width > Self.lineByteLimit { splitLine(before: scalar) }
        lines[lines.count - 1].unicodeScalars.append(scalar)
        bytes += width
    }

    /// Continua a linha cheia em outra. Um caractere que ainda está se formando (emoji composto, acento) vai junto.
    private mutating func splitLine(before scalar: Unicode.Scalar) {
        let full = lines.count - 1
        var moved = ""
        if let last = lines[full].last, lines[full].utf8.count > last.utf8.count {
            var joined = String(last)
            joined.unicodeScalars.append(scalar)
            if joined.count == 1 {
                moved = String(last)
                lines[full].removeLast()
            }
        }
        startLine()
        lines[lines.count - 1] = moved
    }

    private mutating func consume(_ scalar: Unicode.Scalar) {
        switch escape {
        case .start:
            escape = scalar == "[" ? .csi : scalar == "]" ? .osc : .none
            return
        case .csi:
            if (0x40...0x7E).contains(scalar.value) { escape = .none }
            return
        case .osc:
            if scalar == "\u{07}" { escape = .none } else if scalar == "\u{1B}" { escape = .oscEscape }
            return
        case .oscEscape:
            escape = scalar == "\\" ? .none : .osc
            return
        case .none:
            break
        }
        if pendingCarriageReturn {
            pendingCarriageReturn = false
            if scalar != "\n" {
                bytes -= lines[lines.count - 1].utf8.count
                lines[lines.count - 1] = ""
            }
        }
        switch scalar {
        case "\u{1B}": escape = .start
        case "\r": pendingCarriageReturn = true
        case "\n": startLine()
        case "\u{08}", "\u{7F}":
            if let last = lines[lines.count - 1].popLast() { bytes -= last.utf8.count }
        case "\t": add(scalar)
        default:
            if scalar.value >= 0x20 { add(scalar) }
        }
    }
}
