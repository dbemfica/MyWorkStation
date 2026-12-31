import SwiftUI
import AppKit
import Domain

/// Linhas do diff, lado a lado ou em linha, com as ações de cada bloco.
struct GitDiffTable: View {
    struct Actions {
        /// O arquivo está preparado: as ações retiram em vez de preparar.
        let isStaged: Bool
        let apply: (Int, Set<Int>) -> Void
        let revert: ((Int, Set<Int>) -> Void)?
    }

    /// Liga o lado direito ao arquivo local.
    struct Editing {
        let isEnabled: Bool
        /// Cresce quando a pessoa descarta a edição.
        let revision: Int
        let text: (Int) -> String
        let change: (Int, String) -> Void
        let onLetter: (String) -> Bool
        let onEscape: () -> Void
    }

    @Environment(AppModel.self) private var model
    let document: GitDiffDocument
    let isSplit: Bool
    let sides: (old: UIText, new: UIText)
    let blame: GitBlame?
    let actions: Actions?
    var editing: Editing?
    @State private var selectedLines: [Int: Set<Int>] = [:]

    private static let font = Font.system(size: 12, design: .monospaced)
    private static let advance = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular).maximumAdvancement.width
    private static let rowHeight: CGFloat = 20
    private static let numberWidth: CGFloat = 44
    private static let blameWidth: CGFloat = 196

    /// Lado a lado, cada metade cabe na tela; por isso as linhas longas sempre quebram.
    private var wraps: Bool { isSplit || model.git.screen.wrapsLines }
    private var picksLines: Bool { actions != nil && !isSplit }
    private var codeWidth: CGFloat { CGFloat(document.columns) * Self.advance + 24 }

    private var rows: [GitDiffDocument.Row] {
        if !isSplit { return document.unifiedRows }
        return editing == nil ? document.splitRows : document.editableRows
    }

    private func contentWidth(in viewport: CGFloat) -> CGFloat {
        if wraps { return viewport }
        let fixed = 2 * Self.numberWidth + 20 + (picksLines ? 24 : 0) + (blame == nil ? 0 : Self.blameWidth) + codeWidth
        return max(viewport, fixed)
    }

    var body: some View {
        let _ = BodyCounter.hit("GitDiffTable")
        VStack(spacing: 0) {
            if isSplit { sideTitles }
            // A largura vem antes da montagem: a pilha preguiçosa que nasce com largura zero fica vazia.
            GeometryReader { area in
                ScrollViewReader { proxy in
                    ScrollView(wraps ? .vertical : [.horizontal, .vertical]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(rows) { row($0, viewport: area.size.width) }
                        }
                        .frame(width: contentWidth(in: area.size.width), alignment: .leading)
                        .frame(minHeight: wraps ? nil : area.size.height, alignment: .top)
                        .font(Self.font)
                        .textSelection(.enabled)
                    }
                    .onChange(of: model.git.screen.currentHunk) { _, hunk in
                        proxy.scrollTo(GitDiffDocument.Row.header(hunk), anchor: .topLeading)
                    }
                    // Trocar os eixos no lugar também deixa a pilha com a largura antiga.
                    .id(wraps)
                }
            }
        }
        .onChange(of: document.patch) { selectedLines = [:] }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.gitDifferences))
    }

    private var sideTitles: some View {
        HStack(spacing: 0) {
            Text(sides.old).padding(.leading, Size.space3).frame(maxWidth: .infinity, alignment: .leading)
            Rectangle().fill(Palette.separator).frame(width: 1)
            Text(sides.new).padding(.leading, Size.space3).frame(maxWidth: .infinity, alignment: .leading)
        }
        .type(Typo.caption)
        .foregroundStyle(Palette.textSecondary)
        .lineLimit(1)
        .frame(height: 24)
        .background(Palette.sidebar)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
    }

    @ViewBuilder private func row(_ row: GitDiffDocument.Row, viewport: CGFloat) -> some View {
        switch row {
        case .header(let hunk): header(hunk, viewport: viewport)
        case .line(let hunk, let offset): unified(document.hunks[hunk].lines[offset], hunk: hunk, offset: offset)
        case .pair(let hunk, let index):
            let pair = document.hunks[hunk].pairs[index]
            HStack(alignment: .top, spacing: 0) {
                cell(pair.old.map { document.hunks[hunk].lines[$0] }, old: true)
                Rectangle().fill(Palette.separator).frame(width: 1)
                cell(pair.new.map { document.hunks[hunk].lines[$0] }, old: false)
            }
            .modifier(RowHeight(wraps: wraps, height: Self.rowHeight))
        case .editor(let hunk): if let editing { editor(hunk, editing) }
        }
    }

    private func editor(_ hunk: Int, _ editing: Editing) -> some View {
        GitSplitHunkEditor(content: .init(patch: document.patch, hunk: hunk, revision: editing.revision),
                           source: document.hunks[hunk].source, language: document.language,
                           labels: (sideLabel(sides.old, hunk), sideLabel(sides.new, hunk)), isEditable: editing.isEnabled,
                           text: { editing.text(hunk) }, onChange: { editing.change(hunk, $0) },
                           onLetter: editing.onLetter, onEscape: editing.onEscape)
            .frame(maxWidth: .infinity)
    }

    private func sideLabel(_ side: UIText, _ hunk: Int) -> UIText {
        UIText { text in .gitSideHunk(side: text(side), number: "\(hunk + 1)") }
    }

    // MARK: - Bloco

    private func header(_ index: Int, viewport: CGFloat) -> some View {
        let hunk = document.hunks[index]
        let isCurrent = model.git.screen.currentHunk == index && document.hunks.count > 1
        let isNarrow = viewport < 480
        let selection = selectedLines[index, default: []]
        let wholeHunk = isSplit || selection.isEmpty
        return HStack(spacing: Size.space2) {
            Text(hunk.range).foregroundStyle(Palette.info).lineLimit(1).fixedSize()
            if !isNarrow { Text(hunk.context).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.tail) }
            Spacer(minLength: 0)
            if let actions {
                let lines = isSplit ? [] : selection
                if let revert = actions.revert {
                    let title = UIText(wholeHunk ? .gitRevertHunkMenu : .gitRevertLinesMenu)
                    Button(isNarrow ? UIText(.gitRevertMenu) : title) { revert(index, lines) }.clickableCursor().buttonStyle(GitSmallButtonStyle(color: Palette.error, height: 22))
                        .accessibilityLabel(title)
                }
                let title = actions.isStaged ? UIText(wholeHunk ? .gitUnstageHunk : .gitUnstageLines) : UIText(wholeHunk ? .gitStageHunk : .gitStageLines)
                Button(isNarrow ? UIText(actions.isStaged ? .gitUnstageShort : .gitStage) : title) { actions.apply(index, lines) }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle(color: Palette.accent, height: 22))
                    .accessibilityLabel(title)
            }
        }
        .font(.system(size: 11, design: .monospaced))
        .padding(.horizontal, Size.space3)
        // Presa à largura visível: num diff largo, os botões não somem à direita.
        .frame(width: max(viewport, 1), height: 32)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.surface)
        .overlay(alignment: .leading) { if isCurrent { Rectangle().fill(Palette.accent).frame(width: 3) } }
        .overlay(alignment: .top) { if index > 0 { Rectangle().fill(Palette.separator).frame(height: 1) } }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.gitHunkOf(index: "\(index + 1)", hunksCount: "\(document.hunks.count)")))
    }

    // MARK: - Linhas

    private func unified(_ line: GitDiffDocument.Line, hunk: Int, offset: Int) -> some View {
        let kind = line.source.kind
        let isChange = kind == .added || kind == .removed
        let isPicked = selectedLines[hunk]?.contains(offset) == true
        return HStack(alignment: .top, spacing: 0) {
            if picksLines {
                Group {
                    if isChange {
                        Button { toggle(offset, in: hunk) } label: {
                            Image(systemName: isPicked ? "checkmark.square.fill" : "square").font(.system(size: 12))
                                .foregroundStyle(isPicked ? Palette.accent : Palette.textTertiary)
                                .frame(width: 24, height: Self.rowHeight)
                                .contentShape(Rectangle())
                        }
                        .clickableCursor()
                        .buttonStyle(.plain)
                        .accessibilityLabel(isPicked ? UIText(.gitDeselectLine) : UIText(.gitSelectLine))
                    } else { Color.clear }
                }
                .frame(width: 24)
            }
            number(line.source.oldNumber, kind)
            number(line.source.newNumber, kind)
            if let blame { origin(blame.origin(of: line.source)) }
            Text(kind == .added ? "+" : kind == .removed ? "−" : " ")
                .foregroundStyle(kind == .added ? Palette.success : Palette.error)
                .frame(width: 20, height: Self.rowHeight)
                .accessibilityLabel(kind == .added ? UIText(.gitAddition) : kind == .removed ? UIText(.gitRemoval) : .verbatim(""))
            code(line)
        }
        .background(isPicked ? Palette.accent.opacity(0.22) : background(kind))
        .modifier(RowHeight(wraps: wraps, height: Self.rowHeight))
    }

    private func toggle(_ offset: Int, in hunk: Int) {
        if selectedLines[hunk, default: []].remove(offset) == nil { selectedLines[hunk, default: []].insert(offset) }
    }

    private func cell(_ line: GitDiffDocument.Line?, old: Bool) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if let line {
                number(old ? line.source.oldNumber : line.source.newNumber, line.source.kind)
                code(line)
            } else { Color.clear.accessibilityHidden(true) }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(line.map { background($0.source.kind) } ?? Palette.sidebar)
    }

    private func number(_ value: Int?, _ kind: GitDiff.Kind) -> some View {
        Text(value.map(String.init) ?? "")
            .font(.system(size: 11, design: .monospaced))
            .foregroundStyle(kind == .added ? Palette.success : kind == .removed ? Palette.error : Palette.textTertiary)
            .padding(.trailing, Size.space2)
            .frame(width: Self.numberWidth, height: Self.rowHeight, alignment: .trailing)
            .textSelection(.disabled)
    }

    private func code(_ line: GitDiffDocument.Line) -> some View {
        Text(line.text.characters.isEmpty ? AttributedString(" ") : line.text)
            .foregroundStyle(line.source.kind == .note ? Palette.textTertiary : Palette.text)
            .lineLimit(wraps ? nil : 1)
            .fixedSize(horizontal: !wraps, vertical: wraps)
            .padding(.horizontal, Size.space2)
            .padding(.vertical, 2)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func background(_ kind: GitDiff.Kind) -> Color {
        switch kind {
        case .added: Palette.successSurface
        case .removed: Palette.errorSurface
        case .context, .note: .clear
        }
    }

    private func origin(_ origin: GitBlame.Origin?) -> some View {
        Group {
            switch origin {
            case .commit(let line):
                Text("\(Text(line.author).foregroundStyle(Palette.textSecondary)) · \(Text(GitDates.relative(line.date))) · \(String((line.commit ?? "").prefix(7)))")
                    .help(line.summary)
            case .uncommitted: Text(UIText(.gitUncommitted))
            case nil: Text("")
            }
        }
        .font(.system(size: 10.5))
        .foregroundStyle(Palette.textTertiary)
        .lineLimit(1)
        .padding(.horizontal, Size.space2)
        .frame(width: Self.blameWidth, height: Self.rowHeight, alignment: .leading)
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.separator).frame(width: 1) }
    }

    /// Sem quebra, a altura é fixa e a rolagem até um bloco cai no lugar certo.
    private struct RowHeight: ViewModifier {
        let wraps: Bool
        let height: CGFloat
        func body(content: Content) -> some View {
            if wraps { content.fixedSize(horizontal: false, vertical: true) } else { content.frame(height: height) }
        }
    }
}
