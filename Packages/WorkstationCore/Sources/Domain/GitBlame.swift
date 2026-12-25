import Foundation

/// Quem mudou a linha por último. `commit` é `nil` enquanto ela só existe no arquivo local.
public struct GitBlameLine: Hashable, Sendable {
    public let number: Int
    public let text: String
    public let commit: String?
    public let author: String
    public let date: Date
    public let summary: String

    public init(number: Int, text: String, commit: String?, author: String, date: Date, summary: String) {
        self.number = number
        self.text = text
        self.commit = commit
        self.author = author
        self.date = date
        self.summary = summary
    }
}

/// Autoria de um arquivo, ligada a um dos lados do diff.
public struct GitBlame: Hashable, Sendable {
    /// Lado cuja numeração a consulta usou: o arquivo em disco (`new`) ou o último commit (`old`).
    public enum Side: Sendable { case old, new }
    public enum Origin: Hashable, Sendable { case commit(GitBlameLine), uncommitted }

    public let side: Side
    public let lines: [GitBlameLine]

    public init(side: Side, lines: [GitBlameLine]) {
        self.side = side
        self.lines = lines
    }

    /// Origem da linha, ou `nil` quando ela não existe no lado consultado ou o texto não confere.
    public func origin(of line: GitDiff.Line) -> Origin? {
        if line.kind == .added, side == .old { return .uncommitted }
        guard line.kind != .note, let number = side == .new ? line.newNumber : line.oldNumber else { return nil }
        // Arquivo novo: nada foi consultado porque nada tem commit.
        if lines.isEmpty { return .uncommitted }
        guard number > 0, number <= lines.count, lines[number - 1].text == line.text else { return nil }
        let found = lines[number - 1]
        return found.commit == nil ? .uncommitted : .commit(found)
    }
}

/// Commit com autor e data. No histórico de um arquivo, traz o nome que ele tinha ali; sem arquivo, é o commit inteiro.
public struct GitRevision: Hashable, Sendable, Identifiable {
    public let commit: GitCommit
    public let author: String
    public let date: Date
    public let file: GitHistoryFile?
    public var id: String { commit.id }

    public init(commit: GitCommit, author: String, date: Date, file: GitHistoryFile? = nil) {
        self.commit = commit
        self.author = author
        self.date = date
        self.file = file
    }

    /// O mesmo commit, limitado a um arquivo.
    public func showing(_ file: GitHistoryFile) -> GitRevision { GitRevision(commit: commit, author: author, date: date, file: file) }
}
