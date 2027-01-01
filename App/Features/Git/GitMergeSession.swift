import SwiftUI
import Domain

/// Conflito pronto para desenhar: trechos, cores de sintaxe e linhas de cada painel, preparados fora da thread principal.
struct GitMergeDocument: Sendable {
    enum Row: Hashable, Sendable, Identifiable {
        case line(chunk: Int, offset: Int), bar(Int), removed(Int), editor(Int)
        var id: Row { self }
    }

    let merge: GitMerge
    let language: String
    /// Linhas coloridas por lado e por trecho.
    let lines: [GitMergeSide: [[AttributedString]]]
    let rows: [GitMergeSide: [Row]]
    let resultRows: [Row]
    /// Número da primeira linha de cada trecho em cada lado.
    let starts: [GitMergeSide: [Int]]
    /// Posição de cada conflito entre os conflitos do arquivo, a partir de 1.
    let numbers: [Int: Int]
    let columns: Int

    static func prepare(_ conflict: GitConflict, path: String) async -> GitMergeDocument? {
        guard let current = conflict.current, let incoming = conflict.incoming else { return nil }
        return await Task.detached(priority: .userInitiated) {
            GitMergeDocument(GitMerge(base: conflict.base, current: current, incoming: incoming), path: path)
        }.value
    }

    init(_ merge: GitMerge, path: String) {
        self.merge = merge
        language = SyntaxHighlighter.language(forPath: path)
        var lines: [GitMergeSide: [[AttributedString]]] = [:], rows: [GitMergeSide: [Row]] = [:], starts: [GitMergeSide: [Int]] = [:]
        var columns = 0
        for side in GitMergeSide.allCases {
            let texts = merge.chunks.flatMap { $0.lines(side).map(GitMerge.withoutEnding) }
            columns = texts.reduce(columns) { max($0, GitDiffDocument.columns($1)) }
            var colored = GitDiffDocument.highlighted(texts, language: language)[...]
            var next = 1
            for chunk in merge.chunks {
                let count = chunk.lines(side).count
                lines[side, default: []].append(Array(colored.prefix(count)))
                colored = colored.dropFirst(count)
                starts[side, default: []].append(next)
                next += count
                let owns = chunk.sides.contains(side)
                if owns { rows[side, default: []].append(.bar(chunk.id)) }
                if owns, count == 0 { rows[side, default: []].append(.removed(chunk.id)) }
                rows[side, default: []] += (0..<count).map { .line(chunk: chunk.id, offset: $0) }
            }
        }
        self.lines = lines
        self.rows = rows
        self.starts = starts
        self.columns = columns
        resultRows = merge.chunks.flatMap { chunk -> [Row] in
            chunk.kind == .common ? chunk.lines(.current).indices.map { .line(chunk: chunk.id, offset: $0) } : [.bar(chunk.id), .editor(chunk.id)]
        }
        numbers = Dictionary(uniqueKeysWithValues: merge.chunks.filter { $0.kind == .conflict }.enumerated().map { ($0.element.id, $0.offset + 1) })
    }
}

/// Resolução em andamento de um arquivo. Fica no controlador, então trocar de aba não perde as decisões.
@MainActor
@Observable
final class GitMergeSession {
    private(set) var conflict: GitConflict?
    private(set) var document: GitMergeDocument?
    private(set) var failure: AppText?
    var merge: GitMerge?
    /// Texto inteiro do resultado, quando o arquivo já tinha sido editado fora do app.
    var freeText: String?
    private var request = UUID()

    /// O arquivo falta em um dos lados, ou nos dois.
    var isDeleted: Bool { conflict.map { $0.current == nil || $0.incoming == nil } ?? false }

    /// Texto a gravar; `nil` enquanto falta alguma decisão.
    var result: String? {
        if let freeText { return GitConflict.hasMarkers(freeText) ? nil : freeText }
        return merge?.isComplete == true ? merge?.text : nil
    }

    /// Lê o conflito de novo e recomeça as decisões.
    func load(path: String, _ read: () async throws -> GitConflict) async {
        let id = UUID()
        request = id
        do {
            let loaded = try await read()
            let prepared = await GitMergeDocument.prepare(loaded, path: path)
            guard id == request else { return }
            conflict = loaded
            document = prepared
            merge = prepared?.merge
            freeText = loaded.isEditedOutside && prepared != nil ? loaded.working : nil
            failure = nil
        } catch {
            guard id == request, !Task.isCancelled else { return }
            conflict = nil
            document = nil
            merge = nil
            freeText = nil
            failure = WorkspaceErrorText.describe(error)
        }
    }

    /// Deixa o texto editado de lado e parte das versões do Git.
    func startFromGit() {
        freeText = nil
        merge = document?.merge
    }
}

/// Nomes dos lados. No rebase o Git os inverte: `current` é a base nova e `incoming`, o commit da pessoa.
struct GitMergeNames {
    let isRebase: Bool

    func title(_ side: GitMergeSide) -> UIText {
        switch side {
        case .current: UIText(isRebase ? .gitRebaseBase : .gitYourVersion)
        case .incoming: UIText(isRebase ? .gitYourCommit : .gitIncomingVersion)
        }
    }

    /// O nome no meio de uma frase.
    func inline(_ side: GitMergeSide) -> UIText {
        switch side {
        case .current: UIText(isRebase ? .gitInlineRebaseBase : .gitInlineYourVersion)
        case .incoming: UIText(isRebase ? .gitInlineYourCommit : .gitInlineIncomingVersion)
        }
    }
}
