import SwiftUI
import Domain

/// Diff de um arquivo só para leitura, fora da tela do Git: na conversa e nos pull requests.
struct GitDiffView: View {
    let patch: String
    let path: String
    @State private var prepared: (path: String, document: GitDiffDocument)?
    @State private var block = 0

    /// O diff preparado pode ainda ser o anterior.
    private var document: GitDiffDocument? {
        guard let prepared, prepared.path == path, prepared.document.patch == patch else { return nil }
        return prepared.document
    }

    var body: some View {
        Group {
            if let document {
                if document.isTooLarge {
                    Text(UIText(.gitDiffTooLarge))
                } else if document.isBinary {
                    Text(UIText(.gitBinaryFile))
                } else if document.hunks.isEmpty {
                    Text(patch.isEmpty ? UIText(.githubNoTextDifference) : .verbatim(patch))
                        .font(.system(.body, design: .monospaced))
                        .textSelection(.enabled)
                } else {
                    content(document)
                }
            } else {
                ProgressView().controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: [path, patch]) {
            let document = await GitDiffDocument.prepare(patch, path: path)
            guard !Task.isCancelled else { return }
            block = 0
            prepared = (path, document)
        }
    }

    private func content(_ document: GitDiffDocument) -> some View {
        ScrollViewReader { proxy in
            VStack(alignment: .leading, spacing: Size.space2) {
                HStack {
                    Spacer()
                    Button(UIText(.gitPreviousHunk), systemImage: "chevron.up") {
                        block = max(0, block - 1)
                        proxy.scrollTo(GitDiffDocument.Row.header(block), anchor: .top)
                    }
                    .clickableCursor()
                    .labelStyle(.iconOnly)
                    .disabled(block == 0)
                    Button(UIText(.gitNextHunk), systemImage: "chevron.down") {
                        block = min(document.hunks.count - 1, block + 1)
                        proxy.scrollTo(GitDiffDocument.Row.header(block), anchor: .top)
                    }
                    .clickableCursor()
                    .labelStyle(.iconOnly)
                    .disabled(block >= document.hunks.count - 1)
                }
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(document.unifiedRows) { row in
                            switch row {
                            case .header(let hunk):
                                Text(document.hunks[hunk].title).foregroundStyle(.secondary).padding(.vertical, Size.space2)
                            case .line(let hunk, let offset): line(document.hunks[hunk].lines[offset])
                            case .pair, .editor: EmptyView()
                            }
                        }
                    }
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                }
            }
        }
    }

    private func line(_ line: GitDiffDocument.Line) -> some View {
        let addition = line.source.kind == .added
        let removal = line.source.kind == .removed
        let numbers = [line.source.oldNumber, line.source.newNumber]
        return HStack(alignment: .top, spacing: Size.space2) {
            ForEach(numbers.indices, id: \.self) { index in
                Text(numbers[index].map(String.init) ?? "")
                    .foregroundStyle(.secondary)
                    .frame(width: 34, alignment: .trailing)
            }
            Text(addition ? "+" : removal ? "−" : " ")
                .accessibilityLabel(addition ? UIText(.gitAddition) : removal ? UIText(.gitRemoval) : .verbatim(""))
            Text(line.text.characters.isEmpty ? AttributedString(" ") : line.text)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(addition ? Palette.successSurface : removal ? Palette.errorSurface : .clear)
    }
}
