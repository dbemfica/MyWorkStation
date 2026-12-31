import Foundation
import Application
import Domain

/// Só nos testes: compara e cria textos pelo português. O código do app não aceita texto solto.
extension AppText: @retroactive ExpressibleByStringInterpolation, @retroactive ExpressibleByStringLiteral, @retroactive ExpressibleByUnicodeScalarLiteral, @retroactive ExpressibleByExtendedGraphemeClusterLiteral {
    public init(stringLiteral value: String) { self = .verbatim(value) }
}

extension UIText: ExpressibleByStringInterpolation {
    init(stringLiteral value: String) { self = .verbatim(value) }
}

/// Textos que os testes leem como português.
extension AppText {
    func contains(_ text: String) -> Bool { source.contains(text) }
    func hasPrefix(_ text: String) -> Bool { source.hasPrefix(text) }
    func hasSuffix(_ text: String) -> Bool { source.hasSuffix(text) }
    var isEmpty: Bool { source.isEmpty }
}

extension UIText {
    /// O texto em português.
    var source: String { resolved(in: Locale(identifier: "pt_BR")) }
    func contains(_ text: String) -> Bool { source.contains(text) }
    func hasPrefix(_ text: String) -> Bool { source.hasPrefix(text) }
    func hasSuffix(_ text: String) -> Bool { source.hasSuffix(text) }
    var isEmpty: Bool { source.isEmpty }
}

extension GitController {
    /// Avisos em português.
    var notify: (String, Tone) -> Void {
        get { { [onNotice] in onNotice(.verbatim($0), $1) } }
        set { onNotice = { newValue($0.source, $1) } }
    }
}

extension AttachmentDropView {
    var onHover: (String?) -> Void {
        get { { [onSummary] in onSummary($0.map(UIText.verbatim)) } }
        set { onSummary = { newValue($0?.source) } }
    }
}

extension AttachmentDropSummary {
    static func text(for item: ComposerPaste) -> String { let text: UIText = text(for: item); return text.source }
}

extension DashboardChip { var text: String { label.source } }

extension HeadlessApp {
    func text(containing text: AppText) -> Element? { self.text(containing: text.source) }
}

extension Optional where Wrapped == AppText {
    static func == (a: AppText?, b: String) -> Bool { a?.source == b }
}

extension Optional where Wrapped == UIText {
    static func == (a: UIText?, b: String) -> Bool { a?.source == b }
}

extension SubagentGroupPresentation {
    static func title(_ subagents: [ConversationTurn.Subagent]) -> String { let text: UIText = title(subagents); return text.source }
}
