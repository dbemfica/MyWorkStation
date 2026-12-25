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
                TextField("Filtrar arquivos…", text: $screen.query, prompt: Text("Filtrar arquivos…").foregroundStyle(Palette.textTertiary))
                    .textFieldStyle(.plain)
                    .type(Typo.body)
                    .accessibilityIdentifier("git-filter")
                if !screen.query.isEmpty {
                    Button("Limpar filtro", systemImage: "xmark.circle.fill") { screen.query = "" }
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
        .accessibilityLabel("\(title(filter)), \(count)")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func title(_ filter: GitChangeFilter) -> String {
        switch filter {
        case .all: "Todos"
        case .conflict: "Conflitos"
        case .staged: "Preparados"
        case .pending: "Alterados"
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
                GitEmptyLine(text: !screen.query.isEmpty ? "Nenhum arquivo corresponde à busca."
                             : group == .staged ? "Nenhuma alteração preparada." : "Nenhuma alteração pendente.")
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
                GitRowButton(symbol: "minus", label: "Retirar todas") { Task { await git.changePreparation(changes, group: .staged, at: root) } }
            case .pending:
                GitRowButton(symbol: "arrow.uturn.backward", label: "Descartar todas…") {
                    git.screen.confirmation = GitConfirmation(root: root, kind: .discard(changes))
                }
                GitRowButton(symbol: "plus", label: "Preparar todas") { Task { await git.changePreparation(changes, group: .pending, at: root) } }
            }
        }
    }

    private func title(_ group: GitChangeGroup) -> String {
        switch group {
        case .conflict: "Conflitos de mesclagem"
        case .staged: "Alterações preparadas"
        case .pending: "Alterações"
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
    let text: String
    var body: some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            .padding(.leading, 30).padding(.trailing, Size.space3)
            .frame(minHeight: Size.scmRowHeight)
    }
}

/// Título recolhível de uma seção, com contagem e ações.
struct GitSectionHeader<Actions: View>: View {
    let title: String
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
            .accessibilityValue((count.map { "\($0), " } ?? "") + (isCollapsed ? "recolhida" : "aberta"))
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
    let label: String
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
        .accessibilityLabel("Pasta \(row.name)")
        .accessibilityValue(isCollapsed ? "recolhida" : "aberta")
        .contextMenu {
            if group != .conflict {
                Button(group == .staged ? "Retirar da preparação" : "Preparar") {
                    Task { await model.git.changePreparation(row.changes, group: group, at: root) }
                }
            }
            if group == .pending {
                Button("Descartar alterações…", role: .destructive) {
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
            .accessibilityValue(change.stateName + (isSelected ? ", selecionado" : ""))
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
            Button("Histórico do arquivo") { git.screen.sheet = .fileHistory(path: change.path) }
            if change.group != .conflict {
                Button("Autoria por linha") { git.screen.showsBlame = true; open() }
            }
        }
    }

    private func open() { Task { await git.select(change, at: root) } }

    private func prepare() { Task { await git.changePreparation([change], group: change.group, at: root) } }

    private func discard() { git.screen.confirmation = GitConfirmation(root: root, kind: .discard([change])) }

    @ViewBuilder private var actions: some View {
        switch change.group {
        case .conflict: Button("Resolver conflito…") { open() }.clickableCursor()
        case .staged: Button("Retirar da preparação", action: prepare).clickableCursor()
        case .pending:
            Button("Preparar", action: prepare).clickableCursor()
            Button("Descartar alterações…", role: .destructive, action: discard).clickableCursor()
        }
    }

    @ViewBuilder private var hoverActions: some View {
        HStack(spacing: 0) {
            switch change.group {
            case .conflict: GitRowButton(symbol: "exclamationmark.triangle", label: "Resolver conflito…") { open() }
            case .staged: GitRowButton(symbol: "minus", label: "Retirar da preparação", action: prepare)
            case .pending:
                GitRowButton(symbol: "arrow.uturn.backward", label: "Descartar alterações…", action: discard)
                GitRowButton(symbol: "plus", label: "Preparar", action: prepare)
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
            .accessibilityLabel("\(totals.added) linhas a mais, \(totals.removed) a menos")
        }
    }
}

extension GitChange {
    var stateName: String {
        if group == .conflict { return "Em conflito" }
        return switch code {
        case "A": "Adicionado"
        case "?": "Não rastreado"
        case "D": "Excluído"
        case "R": "Renomeado"
        case "C": "Copiado"
        default: "Modificado"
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
