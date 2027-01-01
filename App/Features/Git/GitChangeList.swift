import SwiftUI
import Domain

/// Busca e filtros da lista de alterações.
struct GitFilterBar: View {
    @Environment(AppModel.self) private var model
    let status: GitStatus

    var body: some View {
        @Bindable var screen = model.git.screen
        let active = screen.activeFilter(in: status)
        VStack(alignment: .leading, spacing: Size.space2) {
            HStack(spacing: Size.space2) {
                Image(systemName: "magnifyingglass").font(.system(size: 12)).foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)
                TextField(UIText(.gitFilterFiles), text: $screen.query, prompt: Text(UIText(.gitFilterFiles)).foregroundStyle(Palette.textTertiary))
                    .textFieldStyle(.plain)
                    .type(Typo.body)
                    .accessibilityIdentifier("git-filter")
                if !screen.query.isEmpty {
                    Button(UIText(.gitClearFilter), systemImage: "xmark.circle.fill") { screen.query = "" }
                        .clickableCursor()
                        .labelStyle(.iconOnly)
                        .buttonStyle(PressFeedbackStyle())
                        .foregroundStyle(Palette.textSecondary)
                }
            }
            .padding(.horizontal, Size.space2)
            .frame(height: Size.scmControlHeight)
            .gitField()
            let filters = GitChangeFilter.available(in: status)
            // Numa barra estreita, os filtros quebram em duas linhas em vez de cortar os nomes.
            ViewThatFits(in: .horizontal) {
                chips(filters[...], active: active)
                VStack(alignment: .leading, spacing: Size.space1) {
                    chips(filters.prefix(2), active: active)
                    chips(filters.dropFirst(2), active: active)
                }
            }
        }
        .padding(.horizontal, Size.space3)
        .padding(.vertical, Size.space2)
    }

    private func chips(_ filters: ArraySlice<GitChangeFilter>, active: GitChangeFilter) -> some View {
        HStack(spacing: Size.space1) {
            ForEach(filters, id: \.self) { filter in
                chip(filter, isSelected: filter == active) { model.git.screen.filter = filter }
            }
        }
    }

    private func chip(_ filter: GitChangeFilter, isSelected: Bool, action: @escaping () -> Void) -> some View {
        let count = filter.count(in: status)
        return Button(action: action) {
            HStack(spacing: Size.space1) {
                Text(title(filter))
                Text("\(count)").opacity(0.7).monospacedDigit()
            }
            .type(Typo.caption)
            .fixedSize()
            .foregroundStyle(isSelected ? Palette.accent : Palette.textSecondary)
            .padding(.horizontal, 7)
            .frame(height: 22)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(isSelected ? Palette.selection : .clear))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(isSelected ? Palette.accent.opacity(0.5) : Palette.separator))
            .contentShape(Capsule())
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .focusRing()
        .accessibilityLabel(UIText.joined([title(filter), .verbatim("\(count)")], separator: ", "))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func title(_ filter: GitChangeFilter) -> UIText {
        switch filter {
        case .all: UIText(.gitFilterAll)
        case .conflict: UIText(.gitFilterConflicts)
        case .staged: UIText(.gitFilterStaged)
        case .pending: UIText(.gitFilterChanged)
        }
    }
}

/// Seções roláveis: alterações, stashes e grafo.
struct GitSections: View {
    @Environment(AppModel.self) private var model
    let root: String

    var body: some View {
        let _ = BodyCounter.hit("GitSections")
        let git = model.git
        let screen = git.screen
        let status = git.statuses[root]
        let filter = status.map(screen.activeFilter) ?? .all
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let status {
                    ForEach(filter.groups, id: \.self) { group in
                        let changes = status.reviewChanges(in: group, matching: screen.query)
                        if group != .conflict || !changes.isEmpty { changeSection(group, changes) }
                    }
                }
                if filter == .all {
                    GitStashSection(root: root)
                    GitGraphSection(root: root)
                }
            }
            .padding(.bottom, Size.space3)
        }
        .defaultScrollAnchor(.top)
    }

    @ViewBuilder private func changeSection(_ group: GitChangeGroup, _ changes: [GitChange]) -> some View {
        let screen = model.git.screen
        let isCollapsed = screen.collapsedSections.contains(.group(group))
        GitSectionHeader(title: title(group), count: changes.count, tone: tone(group, isEmpty: changes.isEmpty),
                         isCollapsed: isCollapsed, toggle: { screen.toggle(.group(group)) }) {
            sectionActions(group, changes)
        }
        if !isCollapsed {
            if changes.isEmpty {
                GitEmptyLine(text: !screen.query.isEmpty ? UIText(.gitNoFileMatches)
                             : group == .staged ? UIText(.gitNothingStaged) : UIText(.gitNothingPending))
            } else if screen.showsTree {
                ForEach(GitChangeTree.rows(for: changes, collapsed: collapsedFolders(group))) { row in
                    if let change = row.change { GitChangeRow(root: root, change: change, depth: row.depth, showsFolder: false) }
                    else { GitFolderRow(root: root, group: group, row: row, isCollapsed: collapsedFolders(group).contains(row.id)) }
                }
            } else {
                ForEach(changes) { GitChangeRow(root: root, change: $0, depth: 0, showsFolder: true) }
            }
        }
    }

    private func collapsedFolders(_ group: GitChangeGroup) -> Set<String> {
        let prefix = GitFolderRow.prefix(group)
        return Set(model.git.screen.collapsedFolders.lazy.filter { $0.hasPrefix(prefix) }.map { String($0.dropFirst(prefix.count)) })
    }

    @ViewBuilder private func sectionActions(_ group: GitChangeGroup, _ changes: [GitChange]) -> some View {
        let git = model.git
        if !changes.isEmpty, !git.busy.contains(root) {
            switch group {
            case .conflict: EmptyView()
            case .staged:
                GitRowButton(symbol: "minus", label: UIText(.gitUnstageAll)) { Task { await git.changePreparation(changes, group: .staged, at: root) } }
            case .pending:
                GitRowButton(symbol: "arrow.uturn.backward", label: UIText(.gitDiscardAllMenu)) {
                    git.screen.confirmation = GitConfirmation(root: root, kind: .discard(changes))
                }
                GitRowButton(symbol: "plus", label: UIText(.gitStageAll)) { Task { await git.changePreparation(changes, group: .pending, at: root) } }
            }
        }
    }

    private func title(_ group: GitChangeGroup) -> UIText {
        switch group {
        case .conflict: UIText(.gitMergeConflicts)
        case .staged: UIText(.gitStagedChanges)
        case .pending: UIText(.gitChanges)
        }
    }

    private func tone(_ group: GitChangeGroup, isEmpty: Bool) -> Tone {
        switch group {
        case .conflict: .error
        case .staged: isEmpty ? .neutral : .good
        case .pending: .neutral
        }
    }
}

struct GitEmptyLine: View {
    let text: UIText
    var body: some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            .padding(.leading, 30).padding(.trailing, Size.space3)
            .frame(minHeight: Size.scmRowHeight)
    }
}

/// Título recolhível de uma seção, com contagem e ações.
struct GitSectionHeader<Actions: View>: View {
    let title: UIText
    var count: Int?
    var tone: Tone = .neutral
    let isCollapsed: Bool
    let toggle: () -> Void
    @ViewBuilder var actions: Actions

    var body: some View {
        HStack(spacing: Size.space1) {
            Button(action: toggle) {
                HStack(spacing: Size.space2) {
                    Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(Palette.textSecondary)
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .frame(width: 10)
                    Text(title).type(Typo.label).foregroundStyle(tone == .error ? Palette.error : Palette.text).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing(radius: 0)
            .accessibilityLabel(title)
            .accessibilityValue(UIText.joined([count.map { .verbatim("\($0)") }, UIText(isCollapsed ? .gitCollapsed : .gitExpanded)], separator: ", "))
            .accessibilityAddTraits(.isHeader)
            actions
            if let count {
                Text("\(count)").type(Typo.caption).monospacedDigit().foregroundStyle(tone.foreground)
                    .padding(.horizontal, 6)
                    .frame(minWidth: 20, minHeight: 17)
                    .background(Capsule().fill(tone.surface))
                    .accessibilityHidden(true)
            }
        }
        .padding(.leading, Size.space3)
        .padding(.trailing, Size.space3)
        .frame(height: Size.scmSectionHeight)
        .overlay(alignment: .top) { Rectangle().fill(Palette.separator).frame(height: 1) }
    }
}

/// Botão pequeno de uma linha ou seção.
struct GitRowButton: View {
    let symbol: String
    let label: UIText
    let action: () -> Void

    var body: some View { IconButton(symbol: symbol, label: label, size: 22, iconSize: 12, action: action) }
}

struct GitFolderRow: View {
    @Environment(AppModel.self) private var model
    let root: String
    let group: GitChangeGroup
    let row: GitChangeTree.Row
    let isCollapsed: Bool

    static func prefix(_ group: GitChangeGroup) -> String { group.rawValue + ":" }

    var body: some View {
        Button { model.git.screen.toggleFolder(Self.prefix(group) + row.id) } label: {
            HStack(spacing: 6) {
                Image(systemName: "chevron.right").font(.system(size: 8, weight: .bold))
                    .rotationEffect(.degrees(isCollapsed ? 0 : 90)).frame(width: 10)
                Image(systemName: "folder").font(.system(size: 12))
                Text(row.name).type(Typo.metadata).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 0)
            }
            .foregroundStyle(Palette.textSecondary)
            .padding(.leading, 18 + CGFloat(row.depth) * 14)
            .padding(.trailing, Size.space3)
            .frame(height: Size.scmRowHeight)
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .accessibilityLabel(UIText(.gitFolderNamed(name: row.name)))
        .accessibilityValue(isCollapsed ? UIText(.gitCollapsed) : UIText(.gitExpanded))
        .contextMenu {
            if group != .conflict {
                Button(group == .staged ? UIText(.gitUnstage) : UIText(.gitStage)) {
                    Task { await model.git.changePreparation(row.changes, group: group, at: root) }
                }
            }
            if group == .pending {
                Button(UIText(.gitDiscardChangesMenu), role: .destructive) {
                    model.git.screen.confirmation = GitConfirmation(root: root, kind: .discard(row.changes))
                }
            }
        }
    }
}

struct GitChangeRow: View {
    @Environment(AppModel.self) private var model
    let root: String
    let change: GitChange
    let depth: Int
    let showsFolder: Bool
    @State private var isHovering = false

    private var git: GitController { model.git }

    var body: some View {
        let isSelected = git.selectedChange?.id == change.id
        HStack(spacing: Size.space2) {
            Button(action: open) {
                HStack(spacing: Size.space2) {
                    GitLanguageBadge(name: change.name)
                    HStack(alignment: .firstTextBaseline, spacing: 6) {
                        Text(change.name).type(Typo.body).foregroundStyle(change.code == "D" ? Palette.textSecondary : Palette.text)
                            .strikethrough(change.code == "D")
                            .layoutPriority(1)
                        if showsFolder, !change.folder.isEmpty {
                            Text(change.folder).type(Typo.caption).foregroundStyle(Palette.textTertiary)
                        }
                    }
                    .lineLimit(1)
                    .truncationMode(.tail)
                    Spacer(minLength: 0)
                }
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel(change.path)
            .accessibilityValue(UIText.joined([change.stateName, isSelected ? UIText(.gitSelected) : nil], separator: ", "))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            .accessibilityActions { actions }
            if isHovering { hoverActions } else { totals }
            Text(change.letter).font(.system(size: 12, weight: .semibold, design: .monospaced)).foregroundStyle(change.stateColor)
                .frame(width: 12)
                .accessibilityHidden(true)
        }
        .padding(.leading, 18 + CGFloat(depth) * 14)
        .padding(.trailing, Size.space3)
        .frame(height: Size.scmRowHeight)
        .background(isSelected ? Palette.selection : isHovering ? Palette.hover : .clear)
        .overlay(alignment: .leading) { if isSelected { Rectangle().fill(Palette.accent).frame(width: 2) } }
        .onHover { isHovering = $0 }
        .help(change.originalPath.map { "\($0) → \(change.path)" } ?? change.path)
        .contextMenu {
            actions
            Divider()
            Button(UIText(.gitFileHistory)) { git.screen.sheet = .fileHistory(path: change.path) }
            if change.group != .conflict {
                Button(UIText(.gitLineAuthorship)) { git.screen.showsBlame = true; open() }
            }
        }
    }

    private func open() { Task { await git.select(change, at: root) } }

    private func prepare() { Task { await git.changePreparation([change], group: change.group, at: root) } }

    private func discard() { git.screen.confirmation = GitConfirmation(root: root, kind: .discard([change])) }

    @ViewBuilder private var actions: some View {
        switch change.group {
        case .conflict: Button(UIText(.gitResolveConflictMenu)) { open() }.clickableCursor()
        case .staged: Button(UIText(.gitUnstage), action: prepare).clickableCursor()
        case .pending:
            Button(UIText(.gitStage), action: prepare).clickableCursor()
            Button(UIText(.gitDiscardChangesMenu), role: .destructive, action: discard).clickableCursor()
        }
    }

    @ViewBuilder private var hoverActions: some View {
        HStack(spacing: 0) {
            switch change.group {
            case .conflict: GitRowButton(symbol: "exclamationmark.triangle", label: UIText(.gitResolveConflictMenu)) { open() }
            case .staged: GitRowButton(symbol: "minus", label: UIText(.gitUnstage), action: prepare)
            case .pending:
                GitRowButton(symbol: "arrow.uturn.backward", label: UIText(.gitDiscardChangesMenu), action: discard)
                GitRowButton(symbol: "plus", label: UIText(.gitStage), action: prepare)
            }
        }
        .disabled(git.busy.contains(root))
    }

    @ViewBuilder private var totals: some View {
        if let totals = git.details[root]?.totals[change.id] {
            HStack(spacing: Size.space1) {
                if totals.added > 0 { Text("+\(totals.added)").foregroundStyle(Palette.success) }
                if totals.removed > 0 { Text("−\(totals.removed)").foregroundStyle(Palette.error) }
            }
            .font(.system(size: 11, design: .monospaced))
            .fixedSize()
            .accessibilityLabel(UIText(.gitLineTotals(added: "\(totals.added)", removed: "\(totals.removed)")))
        }
    }
}

extension GitChange {
    var stateName: UIText {
        if group == .conflict { return UIText(.gitStateConflicted) }
        return switch code {
        case "A": UIText(.gitStateAdded)
        case "?": UIText(.gitStateUntracked)
        case "D": UIText(.gitStateDeleted)
        case "R": UIText(.gitStateRenamed)
        case "C": UIText(.gitStateCopied)
        default: UIText(.gitStateModified)
        }
    }

    var stateColor: Color {
        if group == .conflict { return Palette.error }
        return switch code {
        case "A", "?": Palette.success
        case "D": Palette.error
        case "R", "C": Palette.info
        default: Palette.warning
        }
    }
}

/// Selo com a sigla da linguagem do arquivo.
struct GitLanguageBadge: View {
    let name: String

    var body: some View {
        let (text, color) = Self.badge(for: name)
        Text(text).font(.system(size: 8, weight: .bold, design: .monospaced)).foregroundStyle(color)
            .frame(width: 16, height: 16)
            .background(RoundedRectangle(cornerRadius: 4).fill(color.opacity(0.16)))
            .accessibilityHidden(true)
    }

    static func badge(for name: String) -> (String, Color) {
        switch URL(fileURLWithPath: name).pathExtension.lowercased() {
        case "swift": ("SW", Palette.syntaxNumber)
        case "json", "yml", "yaml", "toml", "plist": ("{}", Palette.warning)
        case "ts", "tsx": ("TS", Palette.approval)
        case "js", "jsx", "mjs": ("JS", Palette.warning)
        case "css", "scss": ("#", Palette.sourceTeams)
        case "html", "xml", "svg": ("<>", Palette.syntaxNumber)
        case "md", "txt": ("M", Palette.info)
        case "py": ("PY", Palette.syntaxType)
        case "go": ("GO", Palette.syntaxType)
        case "rs": ("RS", Palette.syntaxNumber)
        case "sh", "zsh", "bash": ("$", Palette.success)
        case "c", "h", "m", "cpp", "mm": ("C", Palette.approval)
        case "png", "jpg", "jpeg", "gif", "heic", "webp": ("IM", Palette.syntaxKeyword)
        default: ("F", Palette.textSecondary)
        }
    }
}
