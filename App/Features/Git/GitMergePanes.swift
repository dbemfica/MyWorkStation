import SwiftUI
import AppKit
import Domain

/// Painéis do conflito, com a divisória entre as versões e o resultado.
struct GitMergePanes: View {
    @Environment(AppModel.self) private var model
    let session: GitMergeSession
    let document: GitMergeDocument
    let names: GitMergeNames
    let labels: (current: String, incoming: String)?
    let sides: [GitMergeSide]
    /// Quanto a divisória andou no arraste em andamento.
    @GestureState private var drag: CGFloat = 0

    var body: some View {
        GeometryReader { area in
            let height = max(area.size.height, 1)
            let share = GitScreenModel.clampedMerge(model.git.screen.mergeShare + drag / height)
            VStack(spacing: 0) {
                HStack(spacing: 0) {
                    ForEach(sides, id: \.self) { side in
                        if side != sides.first { Rectangle().fill(Palette.separator).frame(width: 1) }
                        GitMergeSidePane(session: session, document: document, side: side, names: names,
                                         origin: side == .current ? labels?.current : labels?.incoming)
                    }
                }
                .frame(height: (height * share).rounded())
                divider(height)
                GitMergeResultPane(session: session, document: document)
            }
        }
    }

    private func divider(_ height: CGFloat) -> some View {
        let screen = model.git.screen
        return Rectangle()
            .fill(Palette.separator)
            .frame(height: 1)
            .overlay(Color.clear.frame(height: 7).contentShape(Rectangle())
                .onHover { inside in if inside { NSCursor.resizeUpDown.push() } else { NSCursor.pop() } }
                .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($drag) { value, drag, _ in drag = value.translation.height }
                    .onEnded { screen.mergeShare += $0.translation.height / height }))
            .zIndex(1)
            .accessibilityElement()
            .accessibilityLabel(UIText(.gitVersionsHeight))
            .accessibilityValue(UIText(.gitPercent(int: "\(Int(screen.mergeShare * 100))")))
            .accessibilityAdjustableAction { screen.mergeShare += $0 == .increment ? 0.05 : -0.05 }
    }
}

@MainActor
private enum MergeMetrics {
    static let font = Font.system(size: 12, design: .monospaced)
    static let advance = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular).maximumAdvancement.width
    static let rowHeight = GitCodeEditor.lineHeight
    static let numberWidth: CGFloat = 44

    static func color(_ chunk: GitMerge.Chunk) -> Color {
        if chunk.kind == .conflict { return Palette.error }
        return chunk.base.isEmpty ? Palette.success : Palette.info
    }
}

private struct PaneTitle: View {
    let title: UIText
    let detail: UIText?
    var body: some View {
        HStack(spacing: Size.space2) {
            Text(title).type(Typo.label).foregroundStyle(Palette.text).fixedSize()
            Spacer(minLength: 0)
            if let detail { Text(detail).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.textSecondary).truncationMode(.middle).help(detail) }
        }
        .lineLimit(1)
        .padding(.horizontal, Size.space3)
        .frame(height: 28)
        .background(Palette.sidebar)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
    }
}

private struct LineNumber: View {
    let value: Int
    var body: some View {
        Text(String(value)).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.textTertiary)
            .padding(.trailing, Size.space2)
            .frame(width: MergeMetrics.numberWidth, height: MergeMetrics.rowHeight, alignment: .trailing)
            .textSelection(.disabled)
            .accessibilityHidden(true)
    }
}

private struct CodeLine: View {
    let number: Int
    let text: AttributedString
    var tint = Color.clear
    var body: some View {
        HStack(spacing: 0) {
            LineNumber(value: number)
            Text(text.characters.isEmpty ? AttributedString(" ") : text).foregroundStyle(Palette.text)
                .lineLimit(1).fixedSize().padding(.horizontal, Size.space2)
            Spacer(minLength: 0)
        }
        .frame(height: MergeMetrics.rowHeight)
        .background(tint)
    }
}

/// Faixa que abre um trecho. Fica presa à largura visível, para os botões não sumirem à direita.
private struct ChunkBar<Actions: View>: View {
    let title: UIText
    let color: Color
    let viewport: CGFloat
    @ViewBuilder let actions: Actions
    var body: some View {
        HStack(spacing: Size.space2) {
            Text(title).foregroundStyle(color).lineLimit(1)
            Spacer(minLength: 0)
            actions
        }
        .type(Typo.caption)
        .padding(.horizontal, Size.space3)
        .frame(width: max(viewport, 1), height: 28)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(color.opacity(0.16))
        .overlay(alignment: .leading) { Rectangle().fill(color).frame(width: 3) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
    }
}

/// Uma das versões, só para leitura, com as ações de cada trecho.
private struct GitMergeSidePane: View {
    @Environment(AppModel.self) private var model
    let session: GitMergeSession
    let document: GitMergeDocument
    let side: GitMergeSide
    let names: GitMergeNames
    let origin: String?

    var body: some View {
        VStack(spacing: 0) {
            PaneTitle(title: names.title(side), detail: origin.map(UIText.verbatim))
            GeometryReader { area in
                ScrollView([.horizontal, .vertical]) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(document.rows[side] ?? []) { row($0, viewport: area.size.width) }
                    }
                    .frame(width: max(area.size.width, MergeMetrics.numberWidth + CGFloat(document.columns) * MergeMetrics.advance + 24), alignment: .leading)
                    .frame(minHeight: area.size.height, alignment: .top)
                    .font(MergeMetrics.font)
                    .textSelection(.enabled)
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(names.title(side))
    }

    /// Com o texto livre não há trechos a decidir: as versões ficam só para consulta.
    private func chunk(_ id: Int) -> GitMerge.Chunk {
        (session.freeText == nil ? session.merge : nil)?.chunks[id] ?? document.merge.chunks[id]
    }

    @ViewBuilder private func row(_ row: GitMergeDocument.Row, viewport: CGFloat) -> some View {
        switch row {
        case .line(let id, let offset):
            let chunk = chunk(id)
            CodeLine(number: (document.starts[side]?[id] ?? 1) + offset, text: document.lines[side]?[id][offset] ?? "",
                     tint: chunk.sides.contains(side) ? MergeMetrics.color(chunk).opacity(chunk.decisions[side] == nil ? 0.12 : 0.05) : .clear)
        case .removed(let id):
            Text(UIText(.gitLinesRemovedHere)).type(Typo.caption).foregroundStyle(Palette.textTertiary)
                .padding(.leading, MergeMetrics.numberWidth + Size.space2)
                .frame(maxWidth: .infinity, minHeight: MergeMetrics.rowHeight, alignment: .leading)
                .background(MergeMetrics.color(chunk(id)).opacity(0.05))
        case .bar(let id): bar(chunk(id), viewport: viewport)
        case .editor: EmptyView()
        }
    }

    private func bar(_ chunk: GitMerge.Chunk, viewport: CGFloat) -> some View {
        let name = document.numbers[chunk.id].map { UIText(.gitConflictNumber(value: "\($0)")) } ?? (chunk.base.isEmpty ? UIText(.gitAdditionNoConflict) : UIText(.gitChangeNoConflict))
        let number = document.numbers[chunk.id], isAddition = chunk.base.isEmpty, sideName = names.inline(side)
        let place = UIText { text in
            if let number { .gitPlaceConflict(number: "\(number)", side: text(sideName)) }
            else if isAddition { .gitPlaceAddition(side: text(sideName)) }
            else { .gitPlaceChange(side: text(sideName)) }
        }
        return ChunkBar(title: name, color: chunk.decisions[side] == nil ? MergeMetrics.color(chunk) : Palette.textSecondary, viewport: viewport) {
            if session.freeText == nil {
                switch chunk.decisions[side] {
                case nil:
                    Button(UIText(.gitApply), systemImage: "arrow.down") { session.merge?.apply(side, to: chunk.id) }
                        .clickableCursor()
                        .buttonStyle(GitSmallButtonStyle(color: Palette.accent, height: 20))
                        .accessibilityLabel(UIText { [place = place] text in .gitApplyPlace(place: text(place)) })
                    Button { session.merge?.ignore(side, in: chunk.id) } label: { Image(systemName: "xmark") }
                        .clickableCursor()
                        .buttonStyle(GitSmallButtonStyle(color: Palette.textSecondary, height: 20))
                        .help(UIText(.gitIgnoreSide))
                        .accessibilityLabel(UIText { [place = place] text in .gitIgnorePlace(place: text(place)) })
                case .applied: Label(UIText(.gitApplied), systemImage: "checkmark").foregroundStyle(Palette.success).fixedSize()
                case .ignored: Text(UIText(.gitIgnored)).foregroundStyle(Palette.textSecondary).fixedSize()
                }
            }
        }
    }
}

/// Resultado: trechos comuns para leitura e um editor em cada trecho com decisão.
private struct GitMergeResultPane: View {
    let session: GitMergeSession
    let document: GitMergeDocument

    var body: some View {
        VStack(spacing: 0) {
            if let text = session.freeText {
                PaneTitle(title: UIText(.gitResult), detail: UIText(.gitCurrentFileText))
                GitCodeEditor(text: text, label: UIText(.gitResult), language: document.language, scrolls: true) { session.freeText = $0 }
            } else if let merge = session.merge {
                let starts = merge.resultStarts
                let count = (starts.last ?? 1) - 1 + (merge.chunks.last?.result.count ?? 0)
                PaneTitle(title: UIText(.gitResult), detail: UIText(.gitLines(count: count)))
                GeometryReader { area in
                    ScrollView([.horizontal, .vertical]) {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(document.resultRows) { row($0, merge: merge, starts: starts, viewport: area.size.width) }
                        }
                        // Folga para digitar além da linha mais larga das versões.
                        .frame(width: max(area.size.width, MergeMetrics.numberWidth + CGFloat(document.columns + 40) * MergeMetrics.advance), alignment: .leading)
                        .frame(minHeight: area.size.height, alignment: .top)
                        .font(MergeMetrics.font)
                    }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.gitResult))
    }

    @ViewBuilder private func row(_ row: GitMergeDocument.Row, merge: GitMerge, starts: [Int], viewport: CGFloat) -> some View {
        switch row {
        case .line(let id, let offset):
            CodeLine(number: starts[id] + offset, text: document.lines[.current]?[id][offset] ?? "")
        case .bar(let id): bar(merge.chunks[id], viewport: viewport)
        case .editor(let id):
            let chunk = merge.chunks[id]
            let count = max(1, chunk.result.count)
            HStack(alignment: .top, spacing: 0) {
                VStack(spacing: 0) { ForEach(0..<count, id: \.self) { LineNumber(value: starts[id] + $0).opacity(chunk.result.isEmpty ? 0 : 1) } }
                GitCodeEditor(text: merge.editableText(id), label: UIText { [name = name(chunk)] text in .gitResultNamed(name: text(name)) }, language: document.language) { session.merge?.edit(id, text: $0) }
                    .frame(maxWidth: .infinity)
            }
            .frame(height: CGFloat(count) * MergeMetrics.rowHeight)
            .background(color(chunk).opacity(0.08))
        case .removed: EmptyView()
        }
    }

    private func name(_ chunk: GitMerge.Chunk) -> UIText { document.numbers[chunk.id].map { UIText(.gitInlineConflict(number: "\($0)")) } ?? UIText(.gitInlineMutation) }
    private func color(_ chunk: GitMerge.Chunk) -> Color { chunk.isResolved ? Palette.success : MergeMetrics.color(chunk) }

    private func bar(_ chunk: GitMerge.Chunk, viewport: CGFloat) -> some View {
        let name = name(chunk)
        return ChunkBar(title: document.numbers[chunk.id].map { UIText(.gitConflictNumber(value: "\($0)")) } ?? UIText(.gitMutationNoConflict), color: color(chunk), viewport: viewport) {
            if chunk.isResolved { Label(UIText(.gitReady), systemImage: "checkmark").foregroundStyle(Palette.success).fixedSize() }
            else if chunk.isEdited {
                Button(UIText(.gitUseThisText)) { session.merge?.confirm(chunk.id) }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle(color: Palette.accent, height: 20))
                    .accessibilityLabel(UIText { [name = name] text in .gitUseThisTextNamed(name: text(name)) })
            } else { Text(UIText(.gitPending)).foregroundStyle(Palette.textSecondary).fixedSize() }
        }
    }
}
