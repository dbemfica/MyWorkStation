import SwiftUI
import Domain
import Application

/// Tudo o que o app sabe de uma sessão, com atalhos para o Git e para os itens citados.
struct SessionDetailsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let sessionID: SessionID
    @State private var loader = SessionDetailsLoader()

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            if let session = model.sessions.info(sessionID) {
                header(session)
                ScrollView {
                    VStack(alignment: .leading, spacing: Size.space5) {
                        gitSection(session)
                        if let details = loader.details {
                            referencesSection(details)
                            agentSection(session)
                            activitySection(session, details)
                            usageSection(details)
                        }
                        section("Identificação") {
                            row("Sessão", session.id.rawValue.uuidString)
                            if let reference = session.providerSessionRef { row("No agente", reference) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                EmptyState(message: "A sessão não está mais disponível.")
                closeButton
            }
        }
        .padding(Size.space5)
        .frame(width: Size.workItemDetailWidth, alignment: .leading)
        .frame(minHeight: 360, idealHeight: 640)
        .background(Palette.overlay)
        .foregroundStyle(Palette.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Detalhes da sessão")
        .accessibilityIdentifier("session-details")
        // Relê quando um turno começa ou termina.
        .task(id: model.sessions.info(sessionID)?.status) { await loader.load(sessionID, from: model) }
    }

    private func header(_ session: AgentSession) -> some View {
        HStack(alignment: .top, spacing: Size.space3) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text("\(session.project) · \(model.agentLabel(session.selection.account))")
                    .type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                Text(session.title).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                Pill(text: session.status.label, symbol: session.status.symbol, tone: session.status.tone)
            }
            Spacer(minLength: 0)
            closeButton
        }
    }

    private var closeButton: some View {
        Button("Fechar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
    }

    // MARK: Git

    private func gitSection(_ session: AgentSession) -> some View {
        section("Git") {
            switch loader.git {
            case .loading: note("Consultando o Git…")
            case .noFolder: note("A sessão não tem pasta de trabalho.")
            case .noRepository:
                if let folder = session.workingDirectory { row("Pasta", folder) }
                note("A pasta da sessão não está num repositório Git.")
            case .failed(let message):
                if let folder = session.workingDirectory { row("Pasta", folder) }
                note("Não foi possível consultar o Git. \(message)")
            case .ready(let location):
                row(location.isWorktree ? "Worktree" : "Pasta", location.root)
                row("Branch", location.status.branch == "(detached)" ? "HEAD destacado" : location.status.branch)
                if let upstream = location.status.upstream {
                    row("Remoto", "\(upstream) · ↓\(location.status.behind) ↑\(location.status.ahead)")
                }
                let count = location.status.changedPathCount
                linkRow("Não commitados", count == 1 ? "1 arquivo modificado" : "\(count) arquivos modificados", hint: "Abre na tela do Git") {
                    Task { await model.openGit(for: sessionID) }
                }
            }
            if let changes = loader.changes {
                linkRow("Desde o início", "\(TurnFilesPresentation.count(changes.files)) · +\(changes.additions) −\(changes.deletions)",
                        hint: "Abre as mudanças da sessão") {
                    model.workspaceSheet = .changes(sessionID, .session)
                }
            }
            if let pr = session.linkedPullRequest?.pullRequest {
                if let url = pr.url {
                    linkRow("Pull request", "#\(pr.number) \(pr.title)", hint: "Abre no navegador") { openURL(url) }
                } else { row("Pull request", "#\(pr.number) \(pr.title)") }
            }
        }
    }

    // MARK: Itens citados

    @ViewBuilder private func referencesSection(_ details: SessionDetails) -> some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            sectionTitle("GitHub e Azure DevOps")
            if details.userReferences.isEmpty && details.agentReferences.isEmpty { note("Nenhum item citado na conversa.") }
            references("Citados por você", details.userReferences)
            references("Citados pelo agente", details.agentReferences)
        }
    }

    @ViewBuilder private func references(_ title: String, _ items: [SessionReference]) -> some View {
        if !items.isEmpty {
            Text(title).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            LazyVStack(alignment: .leading, spacing: Size.space1) {
                ForEach(items, id: \.self) { reference($0) }
            }
        }
    }

    private func reference(_ item: SessionReference) -> some View {
        let line = SessionReferenceLine([item])
        return HStack(spacing: Size.space2) {
            if let asset = line.iconAsset {
                Image(appAsset: asset).renderingMode(.template).resizable().scaledToFit().frame(width: 14, height: 14)
                    .foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(line.text).type(Typo.body).lineLimit(2).textSelection(.enabled)
                if let repository = item.repository { Text(repository).type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
            }
            Spacer(minLength: 0)
            if let url = item.webURL(azureOrganization: model.azureOrganization) {
                IconButton(symbol: "arrow.up.right", label: "Abrir \(item.label) no navegador", size: 28, iconSize: 12) { openURL(url) }
                    .help(url.absoluteString)
            } else {
                Text("Conecte o Azure DevOps para abrir").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    // MARK: Agente, atividade e uso

    private func agentSection(_ session: AgentSession) -> some View {
        section("Agente") {
            row("Agente", model.agentShortName(session.selection.providerID))
            if let account = model.sessions.accountLabel(session.selection.account) { row("Conta", account) }
            row("Modelo", modelText(session))
            row("Raciocínio", (session.runtimeInfo?.effort ?? session.selection.effort).map(EffortLabel.text) ?? "Padrão do modelo")
            row("Velocidade", session.runtimeInfo?.speed ?? session.selection.speed ?? "Padrão")
            row("Permissões", session.runtimeInfo?.permissionDescription ?? "Padrão do agente")
            if let folder = session.runtimeInfo?.workingDirectory ?? session.workingDirectory { row("Pasta do agente", folder) }
            if let version = session.runtimeInfo?.cliVersion { row("Versão da CLI", version) }
            if session.runtimeInfo == nil { note("Os valores efetivos aparecem depois do primeiro turno; até lá, mostra o que foi pedido.") }
        }
    }

    private func modelText(_ session: AgentSession) -> String {
        let requested = model.sessions.model(for: session.selection)?.displayName ?? session.selection.modelID
        guard let effective = session.runtimeInfo?.model, effective != session.selection.modelID else { return requested }
        return "\(effective) (pedido: \(requested))"
    }

    private func activitySection(_ session: AgentSession, _ details: SessionDetails) -> some View {
        section("Atividade") {
            row("Criada em", Self.date(session.createdAt))
            row("Última mudança", Self.date(details.updatedAt))
            if let duration = details.lastTurnDuration { row("Último turno", DurationFormat.text(duration)) }
            row("Mensagens", "\(details.userMessages) suas · \(details.agentMessages) do agente")
            if details.commands > 0 { row("Comandos", "\(details.commands)") }
            if !session.subagents.isEmpty { row("Subagentes", "\(session.subagents.count)") }
            if let goal = session.goal { row("Meta", "\(goal.objective) (\(goal.status.label))") }
            if let error = session.lastError { row("Erro", [error.message, error.recovery].compactMap { $0 }.joined(separator: " ")) }
            if let snoozed = session.snoozedUntil { row("Adiada até", Self.date(snoozed)) }
            if let archived = session.archivedAt { row("Arquivada em", Self.date(archived)) }
            if let delegation = session.delegation {
                linkRow("Sessão de origem", delegation.parentTitle, hint: "Abre a sessão") {
                    dismiss()
                    model.openSession(delegation.parentSessionID)
                }
            }
        }
    }

    private func usageSection(_ details: SessionDetails) -> some View {
        section("Uso") {
            let usage = details.usage
            if let context = details.contextUsage.flatMap(TokenFormat.context) { row("Contexto", context) }
            if usage.totalTokens > 0 {
                row("Tokens", TokenFormat.short(usage.totalTokens))
                row("Entrada", TokenFormat.short(usage.inputTokens))
                row("Saída", TokenFormat.short(usage.outputTokens))
                if usage.cachedInputTokens > 0 { row("Lidos do cache", TokenFormat.short(usage.cachedInputTokens)) }
                if usage.cacheWriteTokens > 0 { row("Gravados no cache", TokenFormat.short(usage.cacheWriteTokens)) }
            }
            if let cost = usage.costUSD { row("Custo estimado", TokenFormat.cost(cost)) }
            linkRow("Todas as sessões", "Ver uso", hint: "Abre a tela de uso") {
                dismiss()
                model.connectors.navigate(to: .usage)
            }
        }
    }

    // MARK: Peças

    private static func date(_ date: Date) -> String { 
        date.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: Locale(identifier: "pt_BR")))
    }

    private func sectionTitle(_ title: String) -> some View {
        Text(title).type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
    }

    private func section<Rows: View>(_ title: String, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            sectionTitle(title)
            rows()
        }
    }

    private func note(_ text: String) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func label(_ text: String) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).frame(width: 128, alignment: .leading)
    }

    private func row(_ title: String, _ value: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Size.space3) {
            label(title)
            Text(value).type(Typo.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func linkRow(_ title: String, _ value: String, hint: String, action: @escaping () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Size.space3) {
            label(title)
            Button(value, action: action)
                .buttonStyle(WSButtonStyle(variant: .link))
                .help(hint)
                .accessibilityHint(hint)
        }
    }
}
