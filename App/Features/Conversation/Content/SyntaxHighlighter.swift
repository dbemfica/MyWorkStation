import SwiftUI
import Synchronization
import Domain

/// Realce de sintaxe dos blocos de código. O resultado fica guardado até um limite de bytes. Mensagem curta é colorida
/// junto com a análise; a longa aparece sem cores e as recebe depois, preparadas fora da thread principal.
final class SyntaxHighlighter: Sendable {
    enum Kind: Equatable, Sendable { case plain, keyword, string, number, comment, type, property }

    struct Token: Equatable, Sendable {
        let kind: Kind
        let text: String
    }

    static let shared = SyntaxHighlighter(limit: 16_000_000)
    /// Bytes que cada trecho ocupa no `AttributedString`, além do texto.
    private static let tokenCost = 60
    /// Acima deste tamanho, em bytes, o código fica sem cores.
    static let maximumSize = 200_000

    private struct Key: Hashable { let language: String; let code: String }
    private struct State {
        var cache: CostLimitedCache<Key, AttributedString>
        var runs = 0
    }

    /// Colore um bloco por vez: quem espera por um código igual já o encontra pronto.
    private actor Worker {
        func run(_ body: () -> AttributedString?) -> AttributedString? { Task.isCancelled ? nil : body() }
    }

    private let state: Mutex<State>
    private let worker = Worker()

    init(limit: Int) { state = Mutex(State(cache: CostLimitedCache(limit: limit))) }

    /// Realces feitos de fato; usado pelos testes.
    var runs: Int { state.withLock { $0.runs } }
    var size: Int { state.withLock { $0.cache.size } }

    /// Diz se o realce deste código já está pronto; usado pelos testes.
    func runs(of code: String, language: String) -> Bool {
        state.withLock { $0.cache.value(for: Key(language: language, code: code)) != nil }
    }

    /// Código com cores, ou `nil` quando a linguagem é desconhecida ou o texto é grande demais.
    func highlighted(_ code: String, language: String?) -> AttributedString? {
        guard let language, !code.isEmpty, code.utf8.count <= Self.maximumSize, SyntaxGrammar.named(language) != nil else { return nil }
        let key = Key(language: language, code: code)
        if let known = state.withLock({ $0.cache.value(for: key) }) { return known }
        guard let tokens = Self.tokens(code, language: language) else { return nil }
        var result = AttributedString()
        // Um conjunto de atributos por cor: os trechos o compartilham, e o resultado ocupa bem menos memória.
        var known: [Kind: AttributeContainer] = [:]
        for token in tokens {
            let attributes = known[token.kind] ?? {
                var new = AttributeContainer()
                new.swiftUI.foregroundColor = token.kind.color
                known[token.kind] = new
                return new
            }()
            result.append(AttributedString(token.text, attributes: attributes))
        }
        state.withLock {
            $0.runs += 1
            $0.cache.store(result, for: key, cost: code.utf8.count + tokens.count * Self.tokenCost)
        }
        return result
    }

    /// Só consulta: `nil` quando as cores ainda não foram preparadas ou já saíram do cache.
    func cached(_ code: String, language: String?) -> AttributedString? {
        guard let language else { return nil }
        return state.withLock { $0.cache.value(for: Key(language: language, code: code)) }
    }

    /// Código com cores, preparado fora da thread principal. Um pedido cancelado antes da vez não é calculado.
    func colored(_ code: String, language: String?) async -> AttributedString? {
        await worker.run { highlighted(code, language: language) }
    }

    /// Prepara todos os blocos de código, inclusive os de listas e citações.
    func warm(_ blocks: [MarkdownBlock]) {
        for block in blocks {
            switch block {
            case let .codeBlock(language, code): _ = highlighted(code, language: language)
            case let .list(_, _, items): for item in items { warm(item.children) }
            case let .quote(inner): warm(inner)
            default: break
            }
        }
    }

    /// Linguagem de um arquivo, pelo nome ou pela extensão.
    static func language(forPath path: String) -> String {
        let name = URL(fileURLWithPath: path).lastPathComponent.lowercased()
        switch name {
        case "containerfile": return "dockerfile"
        case ".bashrc", ".bash_profile", ".zshrc", ".zprofile", ".zshenv", ".profile", ".envrc": return "sh"
        case "gemfile", "rakefile", "podfile", "fastfile", "brewfile": return "rb"
        case "cargo.lock", "pipfile", "poetry.lock": return "toml"
        case "package.resolved": return "json"
        default:
            if name == "dockerfile" || name.hasPrefix("dockerfile.") { return "dockerfile" }
            if name == ".env" || name.hasPrefix(".env.") { return "sh" }
            return (name as NSString).pathExtension
        }
    }

    /// Trechos com cor e a posição de cada um, em UTF-16, como o AppKit conta.
    static func ranges(_ code: String, language: String) -> [(range: NSRange, kind: Kind)] {
        guard code.utf8.count <= maximumSize, let tokens = tokens(code, language: language) else { return [] }
        var location = 0
        return tokens.compactMap { token in
            let range = NSRange(location: location, length: token.text.utf16.count)
            location += range.length
            return token.kind == .plain ? nil : (range, token.kind)
        }
    }

    /// Separa o código em trechos. Juntos, eles são sempre o texto original.
    static func tokens(_ code: String, language: String?) -> [Token]? {
        guard let language, let grammar = SyntaxGrammar.named(language) else { return nil }
        var scanner = Scanner(code: Array(code.utf8), grammar: grammar)
        return scanner.run()
    }
}

extension SyntaxHighlighter.Kind {
    var color: Color? {
        switch self {
        case .plain: nil
        case .keyword: Palette.syntaxKeyword
        case .string: Palette.syntaxString
        case .number: Palette.syntaxNumber
        case .comment: Palette.syntaxComment
        case .type: Palette.syntaxType
        case .property: Palette.syntaxProperty
        }
    }
}

/// Leitura em uma passada, nos bytes UTF-8: os cortes caem sempre em ASCII, então nenhum caractere é partido.
/// Texto ou comentário ainda aberto vai até o fim do que chegou.
private struct Scanner {
    let code: [UInt8]
    let grammar: SyntaxGrammar
    private var index = 0
    private var tokens: [SyntaxHighlighter.Token] = []
    private var plainStart = 0
    /// Bytes que podem abrir um texto; evita comparar os delimitadores a cada caractere.
    private var opensString = [Bool](repeating: false, count: 256)

    init(code: [UInt8], grammar: SyntaxGrammar) {
        self.code = code
        self.grammar = grammar
        for quote in grammar.strings { opensString[Int(quote.open[0])] = true }
    }

    mutating func run() -> [SyntaxHighlighter.Token] {
        if grammar.isMarkup { readMarkup() } else { while index < code.count { readCode() } }
        flushPlain(until: code.count)
        return tokens
    }

    private mutating func readCode() {
        let start = index, byte = code[index]
        if startsLineComment {
            advance { !$0.isNewline }
            emit(.comment, from: start)
        } else if let block = grammar.blockComment, starts(with: block.open) {
            skip(past: block.close, from: block.open.count)
            emit(.comment, from: start)
        } else if opensString[Int(byte)], let quote = grammar.strings.first(where: { starts(with: $0.open) }) {
            guard byte != UInt8(ascii: "'") || opensAtApostrophe else { index += 1; return }
            readString(quote)
            emit(grammar.keys != .none && isQuotedKey ? .property : .string, from: start)
        } else if byte.isDigit || (byte == UInt8(ascii: "-") && index + 1 < code.count && code[index + 1].isDigit && !followsValue) {
            index += 1
            advance { $0.isWord || $0 == UInt8(ascii: ".") }
            emit(.number, from: start)
        } else if byte.isWord || (byte == UInt8(ascii: "@") && grammar.marksAt) {
            index += 1
            let extras = grammar.wordExtras
            advance { $0.isWord || extras.contains($0) }
            readWord(from: start)
        } else if byte == UInt8(ascii: "$"), grammar.marksVariables, index + 1 < code.count, code[index + 1].isWord {
            index += 1
            advance { $0.isWord }
            emit(.property, from: start)
        } else if byte == UInt8(ascii: "#"), readHash() {
            return
        } else if byte == UInt8(ascii: "["), grammar.marksSections, start == 0 || code[start - 1].isNewline {
            advance { !$0.isNewline && $0 != UInt8(ascii: "]") && $0 != UInt8(ascii: ",") }
            guard index < code.count, code[index] == UInt8(ascii: "]") else { return }
            advance { $0 == UInt8(ascii: "]") }
            emit(.type, from: start)
        } else {
            index += 1
        }
    }

    private mutating func readWord(from start: Int) {
        let word = String(decoding: code[start..<index], as: UTF8.self)
        if isKey {
            emit(.property, from: start)
        } else if code[start] == UInt8(ascii: "@") || grammar.keywords.contains(grammar.ignoresCase ? word.lowercased() : word) {
            emit(.keyword, from: start)
        } else if grammar.marksTypes, word.first?.isUppercase == true {
            emit(.type, from: start)
        }
    }

    /// Diretiva do C ou cor do CSS. Devolve `false`, sem avançar, quando não é nenhuma das duas.
    private mutating func readHash() -> Bool {
        let start = index
        guard grammar.marksDirectives || grammar.keys == .declaration else { return false }
        index += 1
        if grammar.marksDirectives {
            advance { $0.isSpace }
            advance { $0.isWord }
            emit(.keyword, from: start)
            return true
        }
        advance { $0.isWord }
        let digits = code[(start + 1)..<index]
        if (3...8).contains(digits.count), digits.allSatisfy(\.isHexDigit) { emit(.number, from: start) }
        return true
    }

    // MARK: - Tags

    private mutating func readMarkup() {
        let cdata = Array("<![CDATA[".utf8), cdataEnd = Array("]]>".utf8)
        while index < code.count {
            let start = index
            if let block = grammar.blockComment, starts(with: block.open) {
                skip(past: block.close, from: block.open.count)
                emit(.comment, from: start)
            } else if starts(with: cdata) {
                skip(past: cdataEnd, from: cdata.count)
            } else if code[index] == UInt8(ascii: "<") {
                index += 1
                let isClosing = index < code.count && code[index] == UInt8(ascii: "/")
                if index < code.count, "/!?".utf8.contains(code[index]) { index += 1 }
                guard index < code.count, code[index].isWord else { continue }
                let nameStart = index
                advance(while: Self.isName)
                let name = String(decoding: code[nameStart..<index], as: UTF8.self).lowercased()
                emit(.keyword, from: nameStart)
                readAttributes()
                // O conteúdo destes não é marcação: um `a<b` ali não abre tag.
                if !isClosing, name == "script" || name == "style", index < code.count, code[index - 1] != UInt8(ascii: "/") {
                    let end = Array("</".utf8)
                    while index < code.count, !starts(with: end) { index += 1 }
                }
            } else {
                index += 1
            }
        }
    }

    /// Vai até o `>` que fecha a tag.
    private mutating func readAttributes() {
        while index < code.count, code[index] != UInt8(ascii: ">") {
            let start = index
            if let quote = grammar.strings.first(where: { starts(with: $0.open) }) {
                readString(quote)
                emit(.string, from: start)
            } else if code[index].isWord {
                advance(while: Self.isName)
                emit(.property, from: start)
            } else {
                index += 1
            }
        }
    }

    private static func isName(_ byte: UInt8) -> Bool { byte.isWord || "-:.".utf8.contains(byte) }

    // MARK: - Leitura

    private func starts(with prefix: [UInt8]) -> Bool {
        guard index + prefix.count <= code.count, code[index] == prefix[0] else { return false }
        for offset in 1..<max(prefix.count, 1) where code[index + offset] != prefix[offset] { return false }
        return true
    }

    private mutating func advance(while condition: (UInt8) -> Bool) {
        while index < code.count, condition(code[index]) { index += 1 }
    }

    /// Avança até depois de `end`, ou até o fim do que chegou.
    private mutating func skip(past end: [UInt8], from offset: Int) {
        index += offset
        while index < code.count, !starts(with: end) { index += 1 }
        index = min(index + end.count, code.count)
    }

    private mutating func readString(_ quote: SyntaxGrammar.Quote) {
        index += quote.open.count
        while index < code.count {
            if quote.escapes, code[index] == UInt8(ascii: "\\") {
                index += 1
                // Pula o caractere escapado inteiro, mesmo com mais de um byte.
                if index < code.count { index += 1 }
                advance { $0 & 0xC0 == 0x80 }
            } else if starts(with: quote.close) {
                index += quote.close.count
                return
            } else if !quote.multiline, code[index].isNewline {
                return
            } else {
                index += 1
            }
        }
    }

    private var startsLineComment: Bool {
        guard let comment = grammar.lineComments.first(where: { starts(with: $0.marker) }) else { return false }
        if comment.needsSpace, index > 0, !code[index - 1].isSpace, !code[index - 1].isNewline { return false }
        return !(grammar.hashBracketIsCode && index + 1 < code.count && code[index] == UInt8(ascii: "#") && code[index + 1] == UInt8(ascii: "["))
    }

    private var opensAtApostrophe: Bool {
        switch grammar.apostrophe {
        case .string: return true
        case .text: return index == 0 || !code[index - 1].isWord
        case .character:
            guard index + 2 < code.count else { return false }
            if code[index + 1] == UInt8(ascii: "\\") { return true }
            var end = index + 2
            while end < code.count, code[end] & 0xC0 == 0x80 { end += 1 }
            return end < code.count && code[end] == UInt8(ascii: "'")
        }
    }

    /// O próximo caractere visível separa o nome do valor.
    private var isQuotedKey: Bool {
        code[index...].first { !$0.isSpace && !$0.isNewline } == UInt8(ascii: grammar.keys == .equals ? "=" : ":")
    }

    /// A palavra que acabou de ser lida é o nome de um campo.
    private var isKey: Bool {
        switch grammar.keys {
        case .none, .quoted: return false
        case .colon:
            guard index < code.count, code[index] == UInt8(ascii: ":") else { return false }
            return index + 1 == code.count || code[index + 1].isSpace || code[index + 1].isNewline
        case .equals: return code[index...].first { !$0.isSpace } == UInt8(ascii: "=")
        case .declaration:
            guard code[index...].first(where: { !$0.isSpace }) == UInt8(ascii: ":") else { return false }
            // `a:hover {` é um seletor.
            return code[index...].first { "{};".utf8.contains($0) || $0.isNewline } != UInt8(ascii: "{")
        }
    }

    /// O sinal de menos vem depois de um valor, então é uma subtração.
    private var followsValue: Bool {
        guard let last = code[..<index].last(where: { !$0.isSpace }) else { return false }
        return last.isWord || last == UInt8(ascii: ")") || last == UInt8(ascii: "]")
    }

    private mutating func flushPlain(until end: Int) {
        if plainStart < end { tokens.append(.init(kind: .plain, text: String(decoding: code[plainStart..<end], as: UTF8.self))) }
    }

    private mutating func emit(_ kind: SyntaxHighlighter.Kind, from start: Int) {
        flushPlain(until: start)
        tokens.append(.init(kind: kind, text: String(decoding: code[start..<index], as: UTF8.self)))
        plainStart = index
    }
}

private extension UInt8 {
    var isDigit: Bool { self >= 0x30 && self <= 0x39 }
    /// Letra, número, `_` ou parte de um caractere fora do ASCII.
    var isWord: Bool { isDigit || (self | 0x20) >= 0x61 && (self | 0x20) <= 0x7A || self == 0x5F || self >= 0x80 }
    var isNewline: Bool { self == 0x0A || self == 0x0D }
    var isSpace: Bool { self == 0x20 || self == 0x09 }
    var isHexDigit: Bool { isDigit || (self | 0x20) >= 0x61 && (self | 0x20) <= 0x66 }
}
