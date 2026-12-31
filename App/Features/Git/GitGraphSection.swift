import SwiftUI
import Domain

/// Commits recentes na barra lateral, com as linhas das branches.
struct GitGraphSection: View {
    @Environment(AppModel.self) private var model
    let root: String
    @State private var loaded = Loaded(entries: [])
    @State private var failure: AppText?

    private struct Request: Equatable {
        let root: String
        let revision: UUID
        /// Muda também com um commit feito fora do app.
        let head: String?
        let allBranches: Bool
    }

    /// O grafo é montado uma vez por leitura, não a cada desenho.
    private struct Loaded {
        let entries: [GitRevision]
        let graph: GitHistoryGraph

        init(entries: [GitRevision]) {
            self.entries = entries
            graph = GitHistoryGraph(commits: entries.map(\.commit))
        }
    }

    var body: some View {
        let git = model.git
        let screen = git.screen
        let isCollapsed = screen.collapsedSections.contains(.graph)
        let all = screen.showsAllBranches
        GitSectionHeader(title: UIText(.gitGraph), count: loaded.entries.count, isCollapsed: isCollapsed, toggle: { screen.toggle(.graph) }) {
            GitRowButton(symbol: all ? "arrow.triangle.branch" : "arrow.triangle.pull",
                         label: all ? UIText(.gitShowCurrentBranchOnly) : UIText(.gitShowAllBranches)) { screen.showsAllBranches.toggle() }
        }
        .task(id: Request(root: root, revision: git.historyRevision, head: git.details[root]?.head?.id, allBranches: all)) { await load() }
        if !isCollapsed {
            if let failure { GitEmptyLine(text: UIText(failure)) }
            else if loaded.entries.isEmpty { GitEmptyLine(text: UIText(.gitNoCommits)) }
            let opened = openedCommit
            ForEach(Array(zip(loaded.entries, loaded.graph.rows)), id: \.0.id) { entry, row in
                GitGraphRow(root: root, entry: entry, row: row, laneCount: loaded.graph.laneCount, isSelected: opened == entry.id)
            }
        }
    }

    private var openedCommit: String? {
        if case .revision(let revision)? = model.git.openTabs.selected { revision.id } else { nil }
    }

    private func load() async {
        do {
            let entries = try await model.git.log(at: root)
            guard !Task.isCancelled else { return }
            loaded = Loaded(entries: entries)
            failure = nil
        } catch {
            guard !Task.isCancelled else { return }
            loaded = Loaded(entries: [])
            failure = WorkspaceErrorText.describe(error)
        }
    }
}

private struct GitGraphRow: View {
    @Environment(AppModel.self) private var model
    let root: String
    let entry: GitRevision
    let row: GitHistoryGraph.Row
    let laneCount: Int
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        let commit = entry.commit
        let labels = commit.labels
        let isHead = labels.contains { $0.kind == .head }
        Button { Task { await model.git.show(.revision(entry), at: root) } } label: {
            HStack(spacing: Size.space2) {
                GitGraphCell(row: row, laneCount: laneCount, isHead: isHead, isMerge: commit.isMerge)
                Text(commit.subject).type(Typo.metadata).fontWeight(isHead ? .semibold : nil)
                    .foregroundStyle(commit.isMerge ? Palette.textSecondary : Palette.text).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let first = labels.first { GitLabelPill(label: first).frame(maxWidth: first.kind == .head ? 52 : 92, alignment: .trailing).layoutPriority(1) }
                if labels.count > 1 { Text("+\(labels.count - 1)").type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize() }
                // Com etiqueta, o espaço do hash fica para a mensagem; ele continua na página e no menu do commit.
                if labels.isEmpty {
                    Text(commit.shortID).font(.system(size: 11, design: .monospaced)).foregroundStyle(Palette.textTertiary).fixedSize()
                }
            }
            .padding(.leading, Size.space3)
            .padding(.trailing, Size.space3)
            .frame(height: Size.scmRowHeight)
            .background(isSelected ? Palette.selection : isHovering ? Palette.hover : .clear)
            .overlay(alignment: .leading) { if isSelected { Rectangle().fill(Palette.accent).frame(width: 2) } }
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .focusRing(radius: 0)
        .onHover { isHovering = $0 }
        .contextMenu { GitCommitActions(root: root, commit: commit) }
        .help(help)
        .accessibilityLabel(commit.subject)
        .accessibilityValue(value)
        .accessibilityHint(UIText(.gitOpensCommitTab))
    }

    private var help: UIText {
        let origin = UIText.joined([.verbatim(entry.author), GitDates.relative(entry.date)])
        return .joined([.verbatim(entry.commit.subject), origin] + entry.commit.labels.map { .verbatim($0.name) }, separator: "\n")
    }

    private var value: UIText {
        var parts: [UIText] = [.verbatim(entry.author), GitDates.relative(entry.date)]
        if entry.commit.isMerge { parts.append(.verbatim("merge")) }
        parts += entry.commit.labels.map { .verbatim($0.name) }
        if isSelected { parts.append(UIText(.gitSelected)) }
        return .joined(parts, separator: ", ")
    }
}

/// Linhas e ponto de um commit. A cor segue a coluna.
private struct GitGraphCell: View {
    /// Colunas além destas não aparecem, para sobrar espaço para a mensagem.
    private static let maximumLanes = 6
    private static let step: CGFloat = 11
    private static let colors = [Palette.accent, Palette.info, Palette.warning, Palette.error, Palette.textSecondary]

    let row: GitHistoryGraph.Row
    let laneCount: Int
    let isHead: Bool
    let isMerge: Bool

    var body: some View {
        // O Canvas desenha fora do ator principal: captura os valores antes.
        let colors = Self.colors
        let step = Self.step
        let sidebar = Palette.sidebar
        return Canvas { context, size in
            func x(_ lane: Int) -> CGFloat { (CGFloat(lane) + 0.5) * step }
            func color(_ lane: Int) -> Color { colors[lane % colors.count] }
            let middle = size.height / 2
            func stroke(_ from: CGPoint, _ to: CGPoint, _ color: Color) {
                var path = Path()
                path.move(to: from)
                if from.x == to.x { path.addLine(to: to) }
                else {
                    let turn = (from.y + to.y) / 2
                    path.addCurve(to: to, control1: CGPoint(x: from.x, y: turn), control2: CGPoint(x: to.x, y: turn))
                }
                context.stroke(path, with: .color(color.opacity(0.8)), lineWidth: 1.6)
            }
            for edge in row.through { stroke(CGPoint(x: x(edge.from), y: 0), CGPoint(x: x(edge.to), y: size.height), color(edge.to)) }
            let center = CGPoint(x: x(row.lane), y: middle)
            if row.hasChild { stroke(CGPoint(x: center.x, y: 0), center, color(row.lane)) }
            for target in row.outgoing { stroke(center, CGPoint(x: x(target), y: size.height), color(target)) }
            func circle(_ radius: CGFloat) -> Path {
                Path(ellipseIn: CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2))
            }
            if isHead { context.fill(circle(6), with: .color(color(row.lane).opacity(0.28))) }
            context.fill(circle(isMerge ? 4 : 3.5), with: .color(isMerge ? sidebar : color(row.lane)))
            if isMerge { context.stroke(circle(3.5), with: .color(color(row.lane)), lineWidth: 1.8) }
        }
        .frame(width: CGFloat(min(Self.maximumLanes, laneCount)) * Self.step + 2)
        .clipped()
        .accessibilityHidden(true)
    }
}

/// Etiqueta de HEAD, branch, remota ou tag.
struct GitLabelPill: View {
    let label: GitCommitLabel

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8, weight: .semibold)) }
            Text(label.name).lineLimit(1).truncationMode(.middle)
        }
        .type(Typo.caption)
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .frame(height: 17)
        .background(Capsule().fill(color.opacity(0.14)))
        .help(label.name)
    }

    private var symbol: String? {
        switch label.kind {
        case .head: nil
        case .branch: "arrow.triangle.branch"
        case .remote: "cloud"
        case .tag: "tag"
        }
    }

    private var color: Color {
        switch label.kind {
        case .head: Palette.accent
        case .branch: Palette.info
        case .remote: Palette.textSecondary
        case .tag: Palette.warning
        }
    }
}
