import AppKit
import Foundation
import SwiftUI
import Testing

/// O cursor físico não pode ser testado sem mover o mouse. O teste garante a regra que o decide e que nenhum
/// controle clicável do app fique sem ela.
@Suite("Cursor de clique")
struct ClickableCursorTests {
    @Test("mostra a mão só quando o controle aceita clique")
    func handOnlyWhenEnabled() {
        #expect(ClickableCursor.showsHand(isEnabled: true))
        #expect(!ClickableCursor.showsHand(isEnabled: false))
    }

    @Test("a varredura acha o controle sem cursor e ignora itens de menu")
    func scannerRules() {
        #expect(ClickableScanner.missing(in: #"Button("A") { go() }.disabled(x)"#).count == 1)
        #expect(ClickableScanner.missing(in: #"Button("A") { go() }.clickableCursor().disabled(x)"#).isEmpty)
        #expect(ClickableScanner.missing(in: #"Button { go() } label: { Text("a") }.buttonStyle(WSButtonStyle())"#).isEmpty)
        #expect(ClickableScanner.missing(in: #"Menu { Button("A") { go() } } label: { Text("a") }.clickableCursor()"#).isEmpty)
        #expect(ClickableScanner.missing(in: #"Text("a").contextMenu { Button("A") { go() } }"#).isEmpty)
        #expect(ClickableScanner.missing(in: #"Toggle("A", isOn: $a).toggleStyle(.switch)"#).count == 1)
    }

    @Test("todo controle clicável das telas usa o cursor de clique")
    func everyControlHasCursor() throws {
        let app = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("App")
        var scanned = 0
        var missing: [String] = []
        for folder in ["Features", "DesignSystem"] {
            let files = try #require(FileManager.default.enumerator(at: app.appendingPathComponent(folder), includingPropertiesForKeys: nil))
            for case let file as URL in files where file.pathExtension == "swift" {
                scanned += 1
                let source = try String(contentsOf: file, encoding: .utf8)
                missing += ClickableScanner.missing(in: source).map { "\(file.lastPathComponent):\($0)" }
            }
        }
        #expect(scanned > 0)
        #expect(missing.isEmpty, "Acrescente .clickableCursor() logo após o controle: \(missing.joined(separator: ", "))")
    }
}

/// Leitura simples dos fontes: acha os controles e confere o primeiro modificador de cada um.
private enum ClickableScanner {
    /// Conteúdo desenhado pelo sistema em menus, alertas e ações de acessibilidade, onde o cursor não é do app.
    private static let systemDrawn = #"(?<![\w.])Menu *(?=[({])|\.(contextMenu|accessibilityActions|alert|confirmationDialog) *(?=[({])|(struct SessionOrganizationMenu|var messageActions|func preparationButton)\b"#
    private static let control = #"(?<![\w.])(Button|Menu|Toggle|Picker|Link|DisclosureGroup) *(?=[({])"#

    /// Linhas dos controles sem cursor.
    static func missing(in source: String) -> [Int] {
        let text = Array(source.utf16)
        let exempt = matches(systemDrawn, source).map { match -> Range<Int> in
            var start = match.upperBound
            // Pula argumentos e tipo até a chave que abre o conteúdo.
            while start < text.count, text[start] != brace { start = text[start] == paren ? skip(text, start) : start + 1 }
            return start..<skip(text, start)
        }
        return matches(control, source).compactMap { match in
            guard !exempt.contains(where: { $0.contains(match.lowerBound) }) else { return nil }
            var end = match.upperBound
            while true {
                let next = skipSpaces(text, end)
                if next < text.count, text[next] == paren || text[next] == brace { end = skip(text, next) }
                else if hasPrefix("label:", text, next) { end = next + 6 }
                else { end = next; break }
            }
            if hasPrefix(".clickableCursor()", text, end) { return nil }
            let isButton = hasPrefix("Button", text, match.lowerBound)
            if isButton, chain(text, from: end).contains("WSButtonStyle") { return nil }
            return text[..<match.lowerBound].count { $0 == 10 } + 1
        }
    }

    private static let paren = UInt16(40), brace = UInt16(123), quote = UInt16(34), backslash = UInt16(92)

    private static func matches(_ pattern: String, _ source: String) -> [Range<Int>] {
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        return regex.matches(in: source, range: NSRange(location: 0, length: source.utf16.count))
            .map { $0.range.location..<($0.range.location + $0.range.length) }
    }

    private static func hasPrefix(_ prefix: String, _ text: [UInt16], _ index: Int) -> Bool {
        text.dropFirst(index).starts(with: prefix.utf16)
    }

    private static func skipSpaces(_ text: [UInt16], _ index: Int) -> Int {
        var index = index
        while index < text.count, text[index] == 32 || text[index] == 10 { index += 1 }
        return index
    }

    /// Modificadores encadeados a partir de `index`.
    private static func chain(_ text: [UInt16], from index: Int) -> String {
        var end = index
        while true {
            var next = skipSpaces(text, end)
            guard next < text.count, text[next] == 46 else { break }
            next += 1
            while next < text.count, let scalar = Unicode.Scalar(text[next]), scalar.properties.isAlphabetic { next += 1 }
            while true {
                let open = next < text.count && text[next] == 32 ? next + 1 : next
                guard open < text.count, text[open] == paren || text[open] == brace else { break }
                next = skip(text, open)
            }
            end = next
        }
        return String(decoding: text[index..<max(index, end)], as: UTF16.self)
    }

    /// Posição logo após o fechamento do parêntese ou da chave em `index`.
    private static func skip(_ text: [UInt16], _ index: Int) -> Int {
        guard index < text.count else { return index }
        let open = text[index], close = open == paren ? UInt16(41) : UInt16(125)
        var depth = 0, quoted = false, position = index
        while position < text.count {
            let unit = text[position]
            if unit == quote, text[position - 1] != backslash { quoted.toggle() }
            if !quoted {
                if unit == open { depth += 1 }
                if unit == close { depth -= 1; if depth == 0 { return position + 1 } }
            }
            position += 1
        }
        return text.count
    }
}
