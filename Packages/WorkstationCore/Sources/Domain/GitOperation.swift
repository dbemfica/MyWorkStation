public enum GitOperation: String, CaseIterable, Sendable {
    case rebase
    case merge
    case cherryPick = "cherry-pick"
    case revert
}

public struct GitConflict: Sendable {
    public let base: String?
    public let current: String?
    public let incoming: String?
    public let working: String?
    /// O arquivo em disco já não é o que o Git deixou ao parar no conflito.
    public let isEditedOutside: Bool

    public init(base: String?, current: String?, incoming: String?, working: String?, isEditedOutside: Bool = false) {
        self.base = base
        self.current = current
        self.incoming = incoming
        self.working = working
        self.isEditedOutside = isEditedOutside
    }

    /// De onde vem cada lado, segundo os marcadores que o Git escreveu.
    public static func labels(in text: String) -> (current: String, incoming: String)? {
        var current: String?
        for line in text.split(whereSeparator: \.isNewline) {
            if current == nil, line.hasPrefix("<<<<<<< ") { current = String(line.dropFirst(8)) }
            if let current, line.hasPrefix(">>>>>>> ") { return (current, String(line.dropFirst(8))) }
        }
        return nil
    }

    public static func hasMarkers(_ text: String) -> Bool {
        text.split(whereSeparator: \.isNewline).contains { $0.hasPrefix("<<<<<<<") || $0.hasPrefix(">>>>>>>") }
    }
}
