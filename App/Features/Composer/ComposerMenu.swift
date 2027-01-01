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
    var title: UIText
    var detail: UIText
    var action: Action
}

enum ComposerMenuItems {
    /// Comandos do app que não pedem argumento e rodam direto ao escolher.
    static let immediate: Set<String> = ["model", "clear", "compact", "context", "fork", "restart"]

    @MainActor
    static func items(for trigger: ComposerTrigger, session: AgentSession, model: AppModel) -> [ComposerMenuItem] {
        let account = session.selection.account
        switch trigger.kind {
        case .command:
            // Só os do agente têm limite: a lista deles não é da pessoa nem do app, e pode ser longa.
            var agentCommands = 0
            return model.sessions.commandSuggestions(session.id, query: trigger.query).filter { c in
                guard c.source == .provider else { return true }
                agentCommands += 1
                return agentCommands <= 12
            }.map { c in
                ComposerMenuItem(id: "c-\(c.name)", title: .verbatim("/\(c.name)"), detail: UIText(c.detail),
                                 action: c.source == .app && immediate.contains(c.name) ? .run("/\(c.name)") : .insert("/\(c.name) "))
            }
        case .file:
            return model.projectFiles.results(for: session.id).map { entry in
                ComposerMenuItem(id: "f-\(entry.path)", title: .verbatim(entry.isDirectory ? entry.name + "/" : entry.name), detail: .verbatim(entry.folder),
                                 action: .insert(FileMention.text(entry.path)))
            }
        case .reference:
            guard let menu = model.referenceMenu(for: session.id, query: trigger.query) else { return [] }
            let found = menu.items.map { item in
                ComposerMenuItem(id: "r-\(item.id)", title: .verbatim("#\(item.number) \(item.title)"), detail: item.detail(showsSource: menu.hasAzure),
                                 action: .insertReference(item, text: ReferenceMention.text(item, isSessionRepository: menu.gitHub?.isSessionRepository == true)))
            }
            guard menu.canShowClosed else { return found }
            return found + [ComposerMenuItem(id: "r-more", title: UIText(.composerSeeMore), detail: UIText(.composerIncludeClosedOnes), action: .showClosed)]
        case .skillMention, .skillInsert:
            let style = model.sessions.runtimeCapabilities(account).skillMention ?? .dollar
            return model.tools.suggestions(account: account, query: trigger.query, providerSkills: session.runtimeInfo?.skills ?? [])
                .prefix(12).map { skill in
                    let detail = UIText.joined([.verbatim(skill.description), skill.sourceText])
                    if trigger.kind == .skillInsert {
                        return ComposerMenuItem(id: "i-\(skill.id)", title: .verbatim(":\(skill.name)"), detail: detail, action: .insertSkill(skill))
                    }
                    return ComposerMenuItem(id: "m-\(skill.id)", title: .verbatim("$\(skill.name)"), detail: detail,
                                            action: .insert(SkillInsertion.mention(skill.name, style: style, atStart: trigger.location == 0)))
                }
        }
    }
}

private extension RepositoryReference {
    /// Tipo e estado, como em "Issue · aberta", e a origem quando a lista não é só do GitHub.
    func detail(showsSource: Bool) -> UIText {
        guard showsSource else { return summary }
        return .joined([summary, .verbatim(source == Self.gitHub ? "GitHub" : "\(repository) · Azure DevOps")])
    }

    private var summary: UIText {
        switch (kind, state) {
        case (.issue, .open), (.issue, .draft): UIText(.composerIssueOpen)
        case (.issue, .closed), (.issue, .merged): UIText(.composerIssueClosed)
        case (.pullRequest, .open): UIText(.composerPrOpen)
        case (.pullRequest, .draft): UIText(.composerPrDraft)
        case (.pullRequest, .closed): UIText(.composerPrClosed)
        case (.pullRequest, .merged): UIText(.composerPrMerged)
        case (.workItem, _): .joined([typeName.map { .verbatim($0) } ?? UIText(.composerCard), stateName.map { .verbatim($0) }])
        }
    }
}

extension CombinedReferenceMenu {
    var title: UIText {
        guard hasAzure else { return .joined([UIText(.composerMentionFromGitHub), gitHub.map { .verbatim($0.repository) }]) }
        return gitHub == nil ? UIText(.composerMentionFromAzureDevOps) : UIText(.composerMentionFromGitHubAndAzureDevOps)
    }

    /// Linha abaixo dos resultados; `nil` quando não há o que avisar.
    var statusText: UIText? {
        switch status {
        case .loading: UIText(.composerSearching)
        case .empty: canShowClosed ? UIText(.composerNothingOpenFound) : UIText(.composerNothingFound)
        case .disconnected: UIText(.composerConnectGitHubInSettings)
        case .failed(let message): UIText(message)
        case nil: nil
        }
    }
}

/// Lista flutuante acima do compositor. O teclado continua no editor: ↑/↓ movem, Enter/Tab escolhem, Esc fecha.
struct ComposerMenuView: View {
    let title: UIText
    let items: [ComposerMenuItem]
    let selected: Int
    /// Andamento ou problema da busca, mostrado abaixo dos itens.
    var status: UIText? = nil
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
                        .accessibilityLabel(.joined([item.title, item.detail], separator: ", "))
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
