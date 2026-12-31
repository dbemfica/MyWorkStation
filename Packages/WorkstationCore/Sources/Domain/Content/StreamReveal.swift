import Foundation

/// Decide o que mostrar de uma resposta que ainda está chegando: só até o último bloco Markdown pronto, no
/// máximo uma vez por intervalo. Se nenhum texto novo chegar durante a espera, mostra tudo. Não tem relógio:
/// quem usa informa o instante e agenda a próxima chamada para `deadline`.
public struct StreamReveal: Sendable {
    /// Trecho do começo do texto que já pode aparecer. Só muda o fim, salvo quando o provedor reescreve o texto.
    public private(set) var displayed: String
    /// Instante em que há algo novo a mostrar mesmo sem texto novo.
    public private(set) var deadline: Duration?
    /// Linhas terminadas já lidas; usado pelos testes.
    public var scannedLines: Int { scan.lines }

    private var interval: Duration
    private var idle: Duration
    private var latest: String
    private var scan = Scan()
    private var changedAt = Duration.zero
    private var releasedAt: Duration?

    /// `text` é o que a mensagem já tinha quando a tela foi montada, mostrado de imediato.
    public init(showing text: String = "", interval: Duration = .milliseconds(400), idle: Duration = .milliseconds(800)) {
        self.interval = interval
        self.idle = idle
        latest = text
        displayed = text
        scan.advance(text)
    }

    /// Recebe o texto inteiro até agora. Chamar de novo com o mesmo texto só aplica a passagem do tempo.
    public mutating func update(_ text: String, now: Duration) {
        if !Self.same(text, latest) {
            if !Self.extends(text, latest) { scan = Scan() }
            latest = text
            changedAt = now
            scan.advance(text)
            if !Self.extends(text, displayed) {
                displayed = text
                releasedAt = now
            }
        }
        release(now: now)
    }

    /// Troca o ritmo e recalcula os prazos a partir da última entrega e da última mudança do texto.
    public mutating func setPace(interval: Duration, idle: Duration, now: Duration) {
        self.interval = interval
        self.idle = idle
        release(now: now)
    }

    /// Mostra tudo o que chegou, inclusive o trecho incompleto.
    public mutating func releaseAll(_ text: String, now: Duration) {
        update(text, now: now)
        deadline = nil
        guard displayed.utf8.count != latest.utf8.count else { return }
        displayed = latest
        releasedAt = now
    }

    private mutating func release(now: Duration) {
        deadline = nil
        let shown = displayed.utf8.count
        guard latest.utf8.count > shown else { return }
        if now - changedAt >= idle {
            displayed = latest
            releasedAt = now
            return
        }
        deadline = changedAt + idle
        guard let boundary = scan.readyBoundary(latest), boundary > shown else { return }
        if let releasedAt, now - releasedAt < interval {
            deadline = min(changedAt + idle, releasedAt + interval)
            return
        }
        let ready = String(decoding: latest.utf8.prefix(boundary), as: UTF8.self)
        // Um começo só de espaços ainda não é um bloco.
        guard !ready.allSatisfy(\.isWhitespace) else { return }
        displayed = ready
        releasedAt = now
        if ready.utf8.count == latest.utf8.count { deadline = nil }
    }

    // Comparação por bytes: a de `String` trata formas Unicode equivalentes como iguais.
    private static func same(_ a: String, _ b: String) -> Bool {
        a.utf8.count == b.utf8.count && extends(a, b)
    }

    private static func extends(_ text: String, _ prefix: String) -> Bool {
        var text = text, prefix = prefix
        return text.withUTF8 { text in
            prefix.withUTF8 { prefix in
                guard prefix.count <= text.count else { return false }
                guard let a = text.baseAddress, let b = prefix.baseAddress else { return true }
                return memcmp(a, b, prefix.count) == 0
            }
        }
    }
}

/// Leitura das linhas terminadas, retomada a cada trecho. Posições em bytes UTF-8.
private struct Scan: Sendable {
    private struct Fence: Sendable {
        let marker: Character
        let length: Int
        /// Cerca aberta na linha de um item de lista: acaba numa linha com menos recuo que isto.
        let minimumIndent: Int
    }

    private(set) var lines = 0
    /// Começo da primeira linha ainda sem fim.
    private var lineStart = 0
    private var fence: Fence?
    private var boundary: Int?
    private var titleAwaitingContent = false

    mutating func advance(_ text: String) {
        var text = text
        text.withUTF8 { bytes in
            var index = lineStart
            while index < bytes.count {
                let byte = bytes[index]
                var end: Int?
                if byte == UInt8(ascii: "\n") {
                    end = index + 1
                } else if byte == UInt8(ascii: "\r"), index + 1 < bytes.count {
                    // Um `\r` no fim do texto espera o próximo byte: pode ser metade de um `\r\n`.
                    end = bytes[index + 1] == UInt8(ascii: "\n") ? index + 2 : index + 1
                }
                if let end {
                    read(Self.line(bytes[lineStart..<index]), end: end)
                    lineStart = end
                    index = end
                } else {
                    index += 1
                }
            }
        }
    }

    /// Ponto de corte mais recente. A linha incompleta ainda pode mudar, então o começo de um item nela não é guardado.
    func readyBoundary(_ text: String) -> Int? {
        guard fence == nil, lineStart > 0, !titleAwaitingContent else { return boundary }
        var text = text
        let partial = text.withUTF8 { Self.line($0[lineStart...]) }
        switch MarkdownLine.classify(partial[...]) {
        case .bullet, .ordered: return lineStart
        default: return boundary
        }
    }

    /// Como o `MarkdownParser` vê a linha, sem o espaço do fim.
    private static func line(_ bytes: Slice<UnsafeBufferPointer<UInt8>>) -> String {
        var line = String(decoding: bytes, as: UTF8.self).replacingOccurrences(of: "\t", with: "    ")
        while line.last?.isWhitespace == true { line.removeLast() }
        return line
    }

    private mutating func read(_ line: String, end: Int) {
        lines += 1
        let kind = MarkdownLine.classify(line[...])
        let indent = MarkdownLine.indent(of: line[...])
        if let open = fence, open.minimumIndent > 0, kind != .blank, indent < open.minimumIndent { fence = nil }

        if let open = fence {
            if case let .fence(marker, length, info) = kind, marker == open.marker, length >= open.length, info.isEmpty {
                fence = nil
                boundary = end
            }
            return
        }

        switch kind {
        case .blank:
            if lineStart > 0, !titleAwaitingContent { boundary = end }
            return
        case let .fence(marker, length, _):
            fence = Fence(marker: marker, length: length, minimumIndent: 0)
        case .bullet, .ordered:
            if lineStart > 0, !titleAwaitingContent { boundary = lineStart }
            fence = Self.itemFence(line)
        case .heading where indent == 0:
            if lineStart > 0, !titleAwaitingContent { boundary = lineStart }
        default:
            break
        }
        titleAwaitingContent = Self.isTitle(line, kind: kind, indent: indent)
    }

    /// Título ou linha só em negrito, que não aparece sem o conteúdo que anuncia.
    private static func isTitle(_ line: String, kind: MarkdownLine, indent: Int) -> Bool {
        guard indent <= 3 else { return false }
        if case .heading = kind { return true }
        var body = line.dropFirst(indent)
        if body.hasSuffix(":") { body = body.dropLast() }
        guard body.count > 4, body.hasPrefix("**"), body.hasSuffix("**") else { return false }
        return !body.dropFirst(2).dropLast(2).contains("**")
    }

    /// Cerca aberta depois do marcador de um item, como em "- ```".
    private static func itemFence(_ line: String) -> Fence? {
        let base = MarkdownLine.indent(of: line[...])
        var rest = line[...]
        while true {
            switch MarkdownLine.classify(rest) {
            case let .bullet(_, text), let .ordered(_, _, text):
                rest = text[...]
            case let .fence(marker, length, _):
                // O item continua enquanto a linha tiver mais recuo que o marcador, como no `MarkdownParser`.
                return Fence(marker: marker, length: length, minimumIndent: base + 1)
            default:
                return nil
            }
        }
    }
}
