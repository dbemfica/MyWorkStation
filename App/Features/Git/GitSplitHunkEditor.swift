import SwiftUI
import AppKit
import Domain

/// Um bloco do diff lado a lado, com o lado direito editável.
struct GitSplitHunkEditor: NSViewRepresentable {
    /// O que o editor mostra. Enquanto for igual, o texto digitado e o cursor ficam como estão.
    struct Content: Equatable {
        let patch: String
        let hunk: Int
        /// Cresce quando a pessoa descarta a edição.
        let revision: Int
    }

    let content: Content
    let source: GitDiff.Hunk
    let language: String
    let labels: (old: UIText, new: UIText)
    let isEditable: Bool
    /// Texto já digitado antes, quando a tela volta a este bloco.
    let text: () -> String
    let onChange: (String) -> Void
    /// Letras soltas no lado que não se edita.
    let onLetter: (String) -> Bool
    let onEscape: () -> Void

    func makeNSView(context: Context) -> GitSplitHunkView { GitSplitHunkView() }

    func updateNSView(_ view: GitSplitHunkView, context: Context) {
        view.onChange = onChange
        view.old.onLetter = onLetter
        view.new.onEscape = onEscape
        view.old.setAccessibilityLabel(labels.old.resolved(in: context.environment.locale))
        view.new.setAccessibilityLabel(labels.new.resolved(in: context.environment.locale))
        if view.new.isEditable != isEditable { view.new.isEditable = isEditable }
        guard view.content != content else { return }
        view.show(content, source: source, text: text(), language: language)
    }

    func sizeThatFits(_ proposal: ProposedViewSize, nsView: GitSplitHunkView, context: Context) -> CGSize? {
        guard let width = proposal.width, width.isFinite, width > 0 else { return nil }
        return CGSize(width: width, height: nsView.height(forWidth: width))
    }
}

/// Os dois textos usam o mesmo motor, então cada par de linhas pode ter exatamente a mesma altura.
/// O espaço que alinha os lados é só do desenho: nunca entra no texto.
@MainActor
final class GitSplitHunkView: NSView, NSTextViewDelegate, @preconcurrency NSLayoutManagerDelegate {
    static let numberWidth: CGFloat = 44
    private static let lineHeight = GitCodeEditor.lineHeight
    private static let font = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular)

    let old = GitDiffTextView.make(), new = GitDiffTextView.make()
    var onChange: (String) -> Void = { _ in }
    private(set) var content: GitSplitHunkEditor.Content?
    private(set) var lines: [GitDiff.Line] = []
    private(set) var pairs: [GitDiffRows.Pair] = []
    /// Topo de cada par; o último valor é a altura total.
    private(set) var tops: [CGFloat] = [0]
    private var source: GitDiff.Hunk?
    private var language = ""
    private let painters = (old: GitCodeEditor.Coordinator { _ in }, new: GitCodeEditor.Coordinator { _ in })
    private let undo = UndoManager()
    private var words: Task<Void, Never>?
    private var oldGaps: [CGFloat] = [], newGaps: [CGFloat] = []
    private var arrangedWidth: CGFloat = 0

    init() {
        super.init(frame: .zero)
        clipsToBounds = true
        for view in [old, new] {
            view.layoutManager?.delegate = self
            addSubview(view)
        }
        old.isEditable = false
        new.delegate = self
        painters.old.view = old
        painters.new.view = new
        setAccessibilityElement(false)
    }

    @available(*, unavailable) required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }

    // MARK: Conteúdo

    func show(_ content: GitSplitHunkEditor.Content, source: GitDiff.Hunk, text: String, language: String) {
        self.content = content
        self.source = source
        self.language = language
        let selection = new.selectedRange()
        undo.removeAllActions()
        painters.old.show(source.lines.filter { $0.kind == .context || $0.kind == .removed }.map(Self.shown).joined(separator: "\n"), language: language)
        painters.new.show(text, language: language)
        let length = (new.string as NSString).length
        new.setSelectedRange(NSRange(location: min(selection.location, length), length: 0))
        compare()
    }

    private static func shown(_ line: GitDiff.Line) -> String { line.text.utf8.last == 13 ? String(decoding: line.text.utf8.dropLast(), as: UTF8.self) : line.text }

    func undoManager(for view: NSTextView) -> UndoManager? { undo }

    func textDidChange(_ notification: Notification) {
        painters.new.textDidChange(notification)
        compare()
        onChange(new.string)
    }

    /// Compara os lados de novo e refaz o alinhamento.
    private func compare() {
        guard let source else { return }
        lines = GitDiffEdit.lines(of: source, editedTo: new.string)
        pairs = GitDiffRows.pairs(lines)
        let previous = tops.last
        arrange(width: arrangedWidth)
        if tops.last != previous { invalidateIntrinsicContentSize() }
        needsDisplay = true
        markWords()
    }

    // MARK: Alinhamento

    func height(forWidth width: CGFloat) -> CGFloat {
        if width != arrangedWidth { arrange(width: width) }
        return max(tops.last ?? 0, Self.lineHeight)
    }

    override func layout() {
        super.layout()
        if bounds.width != arrangedWidth { arrange(width: bounds.width) }
    }

    private var middle: CGFloat { ((arrangedWidth - 1) / 2).rounded(.down) }

    private func arrange(width: CGFloat) {
        arrangedWidth = width
        guard width > 2 * Self.numberWidth + 40 else { return }
        let column = middle - Self.numberWidth
        let oldRows = rows(of: old, width: column), newRows = rows(of: new, width: width - middle - 1 - Self.numberWidth)
        var oldGaps = [CGFloat](repeating: 0, count: oldRows.count), newGaps = [CGFloat](repeating: 0, count: newRows.count)
        var oldNext = 0, newNext = 0, oldStart: CGFloat = 0, newStart: CGFloat = 0
        var tops: [CGFloat] = [0]
        tops.reserveCapacity(pairs.count + 1)
        for pair in pairs {
            let left = pair.old == nil || oldNext >= oldRows.count ? 0 : oldRows[oldNext]
            let right = pair.new == nil || newNext >= newRows.count ? 0 : newRows[newNext]
            let height = CGFloat(max(left, right, 1)) * Self.lineHeight
            // O que falta vai depois da linha; antes da primeira, o próprio texto desce.
            if pair.old != nil { oldNext += 1 }
            if oldNext > 0, oldNext <= oldGaps.count { oldGaps[oldNext - 1] += height - CGFloat(left) * Self.lineHeight } else { oldStart += height }
            if pair.new != nil { newNext += 1 }
            if newNext > 0, newNext <= newGaps.count { newGaps[newNext - 1] += height - CGFloat(right) * Self.lineHeight } else { newStart += height }
            tops.append(tops[tops.count - 1] + height)
        }
        // Sem nenhuma linha nova, o cursor fica no alto do bloco.
        if newNext == 0 { newStart = 0 }
        self.tops = tops
        // Guardados antes: o AppKit consulta os espaços assim que a disposição é invalidada.
        let previous = (old: self.oldGaps, new: self.newGaps)
        self.oldGaps = oldGaps
        self.newGaps = newGaps
        relayout(old, from: previous.old, to: oldGaps)
        relayout(new, from: previous.new, to: newGaps)
        let height = max(tops.last ?? 0, Self.lineHeight)
        old.frame = NSRect(x: Self.numberWidth, y: oldStart, width: column, height: height - oldStart)
        new.frame = NSRect(x: middle + 1 + Self.numberWidth, y: newStart, width: width - middle - 1 - Self.numberWidth, height: height - newStart)
        needsDisplay = true
    }

    /// Linhas visuais de cada linha do texto. Só mede com o AppKit as que talvez não caibam na largura.
    private func rows(of view: GitDiffTextView, width: CGFloat) -> [Int] {
        if view.frame.width != width { view.setFrameSize(NSSize(width: width, height: view.frame.height)) }
        view.indexParagraphs()
        guard let manager = view.layoutManager else { return [] }
        let available = width - 2 * Size.space2 - 1
        return view.paragraphs.map { range in
            if range.length == 0 { return 1 }
            let text = (view.string as NSString).substring(with: range)
            if text.utf8.count == range.length, !text.utf8.contains(9), CGFloat(range.length) * GitDiffTextView.advance <= available { return 1 }
            var count = 0
            manager.enumerateLineFragments(forGlyphRange: manager.glyphRange(forCharacterRange: range, actualCharacterRange: nil)) { _, _, _, _, _ in count += 1 }
            return max(count, 1)
        }
    }

    private func relayout(_ view: GitDiffTextView, from current: [CGFloat], to gaps: [CGFloat]) {
        guard current != gaps else { return }
        let first = zip(current, gaps).enumerated().first { $0.element.0 != $0.element.1 }?.offset ?? min(current.count, gaps.count)
        let length = (view.string as NSString).length
        guard view.paragraphs.indices.contains(first) else { return }
        // Inclui a linha anterior: o espaço dela é decidido no desenho da própria linha.
        let start = view.paragraphs[max(0, first - 1)].location
        view.layoutManager?.invalidateLayout(forCharacterRange: NSRange(location: start, length: length - start), actualCharacterRange: nil)
        view.needsDisplay = true
    }

    func layoutManager(_ manager: NSLayoutManager, paragraphSpacingAfterGlyphAt glyph: Int, withProposedLineFragmentRect rect: NSRect) -> CGFloat {
        let isNew = manager === new.layoutManager
        let view = isNew ? new : old, gaps = isNew ? newGaps : oldGaps
        let index = view.paragraph(at: manager.characterIndexForGlyph(at: glyph))
        return gaps.indices.contains(index) ? gaps[index] : 0
    }

    // MARK: Palavras trocadas

    private func markWords() {
        words?.cancel()
        let lines = lines, pairs = pairs, oldText = old.string, newText = new.string
        words = Task { [weak self] in
            let ranges = await Task.detached(priority: .userInitiated) { Self.changedWords(lines, pairs) }.value
            guard !Task.isCancelled, let self, self.old.string == oldText, self.new.string == newText else { return }
            Self.paint(ranges.old, NSColor(Palette.error.opacity(0.32)), in: self.old)
            Self.paint(ranges.new, NSColor(Palette.success.opacity(0.28)), in: self.new)
        }
    }

    private static func paint(_ ranges: [NSRange], _ color: NSColor, in view: NSTextView) {
        guard let manager = view.layoutManager else { return }
        let length = (view.string as NSString).length
        manager.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: length))
        for range in ranges where NSMaxRange(range) <= length { manager.addTemporaryAttribute(.backgroundColor, value: color, forCharacterRange: range) }
    }

    nonisolated private static func changedWords(_ lines: [GitDiff.Line], _ pairs: [GitDiffRows.Pair]) -> (old: [NSRange], new: [NSRange]) {
        var result: (old: [NSRange], new: [NSRange]) = ([], [])
        var oldStart = 0, newStart = 0
        func ranges(_ found: [Range<Int>], in text: String, from start: Int) -> [NSRange] {
            found.map { range in
                let lower = text.index(text.startIndex, offsetBy: range.lowerBound), upper = text.index(lower, offsetBy: range.count)
                let part = NSRange(lower..<upper, in: text)
                return NSRange(location: start + part.location, length: part.length)
            }
        }
        for pair in pairs {
            let before = pair.old.map { lines[$0].text }, after = pair.new.map { lines[$0].text }
            if let before, let after, pair.old != pair.new {
                let changed = GitWordDiff(old: before, new: after)
                result.old += ranges(changed.old, in: before, from: oldStart)
                result.new += ranges(changed.new, in: after, from: newStart)
            }
            if let before { oldStart += before.utf16.count + 1 }
            if let after { newStart += after.utf16.count + 1 }
        }
        return result
    }

    // MARK: Desenho

    override func draw(_ dirtyRect: NSRect) {
        let middle = middle
        for index in pairs.indices where index + 1 < tops.count && tops[index + 1] > dirtyRect.minY && tops[index] < dirtyRect.maxY {
            let y = tops[index], height = tops[index + 1] - y
            side(pairs[index].old.map { lines[$0] }, isOld: true, in: NSRect(x: 0, y: y, width: middle, height: height))
            side(pairs[index].new.map { lines[$0] }, isOld: false, in: NSRect(x: middle + 1, y: y, width: bounds.width - middle - 1, height: height))
        }
        NSColor(Palette.separator).setFill()
        NSRect(x: middle, y: dirtyRect.minY, width: 1, height: dirtyRect.height).fill(using: .sourceOver)
    }

    private func side(_ line: GitDiff.Line?, isOld: Bool, in rect: NSRect) {
        let fill: Color? = switch line?.kind {
        case .added: Palette.successSurface
        case .removed: Palette.errorSurface
        case .context, .note: nil
        case nil: Palette.sidebar
        }
        if let fill {
            NSColor(fill).setFill()
            rect.fill(using: .sourceOver)
        }
        guard let line, let number = isOld ? line.oldNumber : line.newNumber else { return }
        let color = line.kind == .added ? Palette.success : line.kind == .removed ? Palette.error : Palette.textTertiary
        let text = NSAttributedString(string: String(number), attributes: [
            .font: NSFont.monospacedSystemFont(ofSize: 11, weight: .regular), .foregroundColor: NSColor(color),
        ])
        let size = text.size()
        text.draw(at: NSPoint(x: rect.minX + Self.numberWidth - Size.space2 - size.width, y: rect.minY + (Self.lineHeight - size.height) / 2))
    }
}

/// Texto de um dos lados, que sabe onde começa cada linha.
final class GitDiffTextView: NSTextView {
    static let advance = NSFont.monospacedSystemFont(ofSize: 12, weight: .regular).maximumAdvancement.width
    var onLetter: (String) -> Bool = { _ in false }
    var onEscape: () -> Void = {}
    /// Linhas do texto, sem o separador, na mesma divisão de `GitDiffEdit.lines(in:)`.
    private(set) var paragraphs: [NSRange] = []

    static func make() -> GitDiffTextView {
        let view = GitDiffTextView(usingTextLayoutManager: false)
        GitCodeEditor.configure(view)
        view.isVerticallyResizable = false
        view.isHorizontallyResizable = false
        view.textContainer?.widthTracksTextView = true
        view.textContainer?.heightTracksTextView = false
        view.textContainer?.size.height = .greatestFiniteMagnitude
        return view
    }

    func indexParagraphs() {
        let text = string as NSString
        paragraphs.removeAll(keepingCapacity: true)
        var location = 0
        repeat {
            var end = 0, contentsEnd = 0
            text.getParagraphStart(nil, end: &end, contentsEnd: &contentsEnd, for: NSRange(location: location, length: 0))
            paragraphs.append(NSRange(location: location, length: contentsEnd - location))
            if end == contentsEnd { return }
            location = end
        } while true
    }

    func paragraph(at character: Int) -> Int {
        var low = 0, high = paragraphs.count
        while low < high {
            let middle = (low + high) / 2
            if paragraphs[middle].location <= character { low = middle + 1 } else { high = middle }
        }
        return low - 1
    }

    override func keyDown(with event: NSEvent) {
        let modifiers = event.modifierFlags.intersection([.command, .control, .option])
        if !isEditable, modifiers.isEmpty, let letter = event.charactersIgnoringModifiers?.lowercased(), onLetter(letter) { return }
        super.keyDown(with: event)
    }

    /// Esc devolve o teclado ao diff, em vez de abrir a lista de palavras do sistema.
    override func cancelOperation(_ sender: Any?) { onEscape() }
}
