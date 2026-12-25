import SwiftUI
import Domain
import Application

/// Item dos menus `/` (comandos), `$` (citar skill), `:` (inserir skill), `@` (citar arquivo) e `#` (citar issue, PR ou card).
struct ComposerMenuItem: Identifiable, Hashable {
    enum Action: Hashable {
        /// Comando do app sem argumentos: roda ao escolher.
        case run(String)
        /// Insere texto no lugar do gatilho.
        case insert(String)
        /// Insere o corpo do skill (lido do `SKILL.md`).
        case insertSkill(SkillInfo)
        /// Cita a issue, o PR ou o card no texto e no contexto da sessão.
        case insertReference(RepositoryReference, text: String)
        /// Inclui os itens fechados, sem fechar o menu.
        case showClosed
    }
    var id: String
    var title: String
    var detail: String
    var action: Action
}

enum ComposerMenuItems {
    /// Comandos do app que não pedem argumento e rodam direto ao escolher.
    static let immediate: Set<String> = ["model", "clear", "compact", "context", "fork", "restart"]

    @MainActor
    static func items(for trigger: ComposerTrigger, session: AgentSession, model: AppModel) -> [ComposerMenuItem] {
        let provider = session.selection.providerID
        switch trigger.kind {
        case .command:
            return model.sessions.commandSuggestions(session.id, query: trigger.query).prefix(12).map { c in
                ComposerMenuItem(id: "c-\(c.name)", title: "/\(c.name)", detail: c.detail,
                                 action: c.source == .app && immediate.contains(c.name) ? .run("/\(c.name)") : .insert("/\(c.name) "))
            }
        case .file:
            return model.projectFiles.results(for: session.id).map { entry in
                ComposerMenuItem(id: "f-\(entry.path)", title: entry.isDirectory ? entry.name + "/" : entry.name, detail: entry.folder,
                                 action: .insert(FileMention.text(entry.path)))
            }
        case .reference:
            guard let menu = model.referenceMenu(for: session.id, query: trigger.query) else { return [] }
            let found = menu.items.map { item in
                ComposerMenuItem(id: "r-\(item.id)", title: "#\(item.number) \(item.title)", detail: item.detail(showsSource: menu.hasAzure),
                                 action: .insertReference(item, text: ReferenceMention.text(item, isSessionRepository: menu.gitHub?.isSessionRepository == true)))
            }
            guard menu.canShowClosed else { return found }
            return found + [ComposerMenuItem(id: "r-more", title: "Ver mais", detail: "Incluir fechadas", action: .showClosed)]
        case .skillMention, .skillInsert:
            let style = model.sessions.runtimeCapabilities(provider).skillMention ?? .dollar
            return model.tools.suggestions(provider: provider, query: trigger.query, providerSkills: session.runtimeInfo?.skills ?? [])
                .prefix(12).map { skill in
                    let detail = [skill.description, skill.source].filter { !$0.isEmpty }.joined(separator: " · ")
                    if trigger.kind == .skillInsert {
                        return ComposerMenuItem(id: "i-\(skill.id)", title: ":\(skill.name)", detail: detail, action: .insertSkill(skill))
                    }
                    return ComposerMenuItem(id: "m-\(skill.id)", title: "$\(skill.name)", detail: detail,
                                            action: .insert(SkillInsertion.mention(skill.name, style: style, atStart: trigger.location == 0)))
                }
        }
    }
}

private extension RepositoryReference {
    /// Tipo e estado, como em "Issue · aberta", e a origem quando a lista não é só do GitHub.
    func detail(showsSource: Bool) -> String {
        guard showsSource else { return summary }
        return [summary, source == Self.gitHub ? "GitHub" : "\(repository) · Azure DevOps"].joined(separator: " · ")
    }

    private var summary: String {
        switch (kind, state) {
        case (.issue, .open), (.issue, .draft): "Issue · aberta"
        case (.issue, .closed), (.issue, .merged): "Issue · fechada"
        case (.pullRequest, .open): "PR · aberto"
        case (.pullRequest, .draft): "PR · rascunho"
        case (.pullRequest, .closed): "PR · fechado"
        case (.pullRequest, .merged): "PR · mesclado"
        case (.workItem, _): [typeName ?? "Card", stateName].compactMap { $0 }.joined(separator: " · ")
        }
    }
}

extension CombinedReferenceMenu {
    var title: String {
        guard hasAzure else { return "Citar do GitHub" + (gitHub.map { " · \($0.repository)" } ?? "") }
        return gitHub == nil ? "Citar do Azure DevOps" : "Citar do GitHub e do Azure DevOps"
    }

    /// Linha abaixo dos resultados; `nil` quando não há o que avisar.
    var statusText: String? {
        switch status {
        case .loading: "Buscando…"
        case .empty: canShowClosed ? "Nada aberto encontrado." : "Nada encontrado."
        case .disconnected: "Conecte o GitHub em Configurações."
        case .failed(let message): message
        case nil: nil
        }
    }
}

/// Lista flutuante acima do compositor. O teclado continua no editor: ↑/↓ movem, Enter/Tab escolhem, Esc fecha.
struct ComposerMenuView: View {
    let title: String
    let items: [ComposerMenuItem]
    let selected: Int
    /// Andamento ou problema da busca, mostrado abaixo dos itens.
    var status: String? = nil
    let onChoose: (ComposerMenuItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(title)
                .type(Typo.metadata)
                .foregroundStyle(Palette.textSecondary)
                .padding(.horizontal, Size.space3)
                .padding(.vertical, Size.space2)
                .accessibilityAddTraits(.isHeader)
            if !items.isEmpty { list }
            if let status {
                Text(status)
                    .type(Typo.metadata)
                    .foregroundStyle(Palette.textSecondary)
                    .lineLimit(2)
                    .padding(.horizontal, Size.space3)
                    .padding(.vertical, Size.space2)
                    .accessibilityAddTraits(.updatesFrequently)
                    .accessibilityIdentifier("composer-menu-status")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Size.radiusMenu).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusMenu).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(title)
        .accessibilityIdentifier("composer-menu")
    }

    private var list: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                        Button { onChoose(item) } label: {
                            HStack(spacing: Size.space3) {
                                Text(item.title).type(Typo.body).foregroundStyle(Palette.text).lineLimit(1)
                                Text(item.detail).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, Size.space3)
                            .padding(.vertical, Size.space2)
                            .background(index == selected ? Palette.accent.opacity(0.18) : Color.clear)
                            .contentShape(Rectangle())
                        }
                        .clickableCursor()
                        .buttonStyle(.plain)
                        .id(item.id)
                        .accessibilityLabel(item.detail.isEmpty ? item.title : "\(item.title), \(item.detail)")
                        .accessibilityAddTraits(index == selected ? .isSelected : [])
                        .accessibilityIdentifier("composer-menu-item")
                    }
                }
            }
            .frame(maxHeight: 240)
            .onChange(of: selected) { _, new in
                if items.indices.contains(new) { proxy.scrollTo(items[new].id) }
            }
        }
    }
}
