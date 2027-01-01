import SwiftUI
import Domain

/// Diferenças entre uma branch ou tag e o HEAD, arquivo por arquivo.
struct GitCompareView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    let reference: GitReference
    @State private var files: [PatchFile]?
    @State private var selected: String?
    @State private var document: GitDiffDocument?
    @State private var failure: AppText?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    SectionTitle(text: UIText(.gitCompareWithHead))
                    Text(UIText(.gitCompareFromTo(name: reference.name, branch: model.git.statuses[root]?.branch ?? "HEAD"))).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                IconButton(symbol: "xmark", label: UIText(.commonClose), size: Size.scmRowHeight, iconSize: 14) { dismiss() }.keyboardShortcut(.cancelAction)
            }
            .padding(Size.space4)
            Divider().overlay(Palette.separator)
            content.frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .frame(width: 860, height: 560)
        .background(Palette.surface)
        .task {
            do {
                let patch = try await model.git.compare(reference, at: root)
                let split = await Task.detached(priority: .userInitiated) { PatchFile.split(patch) }.value
                guard !Task.isCancelled else { return }
                files = split
                selected = split.first?.path
            } catch { if !Task.isCancelled { failure = WorkspaceErrorText.describe(error) } }
        }
        .task(id: selected) {
            document = nil
            guard let file = files?.first(where: { $0.path == selected }) else { return }
            let prepared = await GitDiffDocument.prepare(file.patch, path: file.path)
            if !Task.isCancelled { document = prepared }
        }
    }

    @ViewBuilder private var content: some View {
        if let failure { InlineNotice(tone: .error, title: UIText(failure)).padding(Size.space3) }
        else if let files {
            if files.isEmpty { EmptyState(message: UIText(.gitNoDifference)) }
            else {
                HStack(spacing: 0) {
                    ScrollView {
                        LazyVStack(spacing: 2) { ForEach(files, id: \.path, content: row) }.padding(Size.space2)
                    }
                    .frame(width: 260)
                    .background(Palette.sidebar)
                    Rectangle().fill(Palette.separator).frame(width: 1)
                    diff.frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        } else { ProgressView(UIText(.gitComparing)).controlSize(.small) }
    }

    private func row(_ file: PatchFile) -> some View {
        let name = file.path.split(separator: "/").last.map(String.init) ?? file.path
        return Button { selected = file.path } label: {
            HStack(spacing: Size.space2) {
                GitLanguageBadge(name: name)
                Text(name).type(Typo.metadata).foregroundStyle(selected == file.path ? Palette.accent : Palette.text).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, Size.space2)
            .frame(height: Size.scmRowHeight)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(selected == file.path ? Palette.selection : .clear))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing()
        .help(file.path)
        .accessibilityLabel(file.path)
        .accessibilityAddTraits(selected == file.path ? .isSelected : [])
    }

    @ViewBuilder private var diff: some View {
        if let document {
            if document.isTooLarge { EmptyState(message: UIText(.gitDiffTooLarge)) }
            else if document.isBinary { EmptyState(message: UIText(.gitBinaryFile)) }
            else if document.hunks.isEmpty { EmptyState(message: UIText(.githubNoTextDifference)) }
            else { GitDiffTable(document: document, isSplit: false, sides: (.verbatim(reference.name), .verbatim("HEAD")), blame: nil, actions: nil) }
        } else { ProgressView().controlSize(.small) }
    }
}
