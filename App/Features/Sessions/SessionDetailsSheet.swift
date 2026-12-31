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
                        section(UIText(.sessionIdentification)) {
                            row(UIText(.sessionSession), session.id.rawValue.uuidString)
                            if let reference = session.providerSessionRef { row(UIText(.sessionInTheAgent), reference) }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            } else {
                EmptyState(message: UIText(.sessionThisSessionIsNoLongerAvailable))
                closeButton
            }
        }
        .padding(Size.space5)
        .frame(width: Size.workItemDetailWidth, alignment: .leading)
        .frame(minHeight: 360, idealHeight: 640)
        .background(Palette.overlay)
        .foregroundStyle(Palette.text)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.sessionSessionDetails))
        .accessibilityIdentifier("session-details")
        // Relê quando um turno começa ou termina.
        .task(id: model.sessions.info(sessionID)?.status) { await loader.load(sessionID, from: model) }
    }

    private func header(_ session: AgentSession) -> some View {
        HStack(alignment: .top, spacing: Size.space3) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(UIText.joined([session.projectText, model.agentLabel(session.selection.account)]))
                    .type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                Text(session.titleText).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis)
                    .fixedSize(horizontal: false, vertical: true).textSelection(.enabled).accessibilityAddTraits(.isHeader)
                Pill(text: session.status.label, symbol: session.status.symbol, tone: session.status.tone)
            }
            Spacer(minLength: 0)
            closeButton
        }
    }

    private var closeButton: some View {
        Button(UIText(.commonClose)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
    }

    // MARK: Git

    private func gitSection(_ session: AgentSession) -> some View {
        section(UIText(.sessionGit)) {
            switch loader.git {
            case .loading: note(UIText(.sessionCheckingGit))
            case .noFolder: note(UIText(.sessionThisSessionHasNoWorkingFolder))
            case .noRepository:
                if let folder = session.workingDirectory { row(UIText(.sessionFolder), folder) }
                note(UIText(.sessionTheSessionFolderIsntInA))
            case .failed(let message):
                if let folder = session.workingDirectory { row(UIText(.sessionFolder), folder) }
                note(UIText { text in .sessionCouldntCheckGit(message: text(UIText(message))) })
            case .ready(let location):
                row(location.isWorktree ? UIText(.sessionWorktree) : UIText(.sessionFolder), location.root)
                row(UIText(.sessionBranch), location.status.branch == "(detached)" ? UIText(.sessionDetachedHead) : .verbatim(location.status.branch))
                if let upstream = location.status.upstream {
                    row(UIText(.sessionRemote), "\(upstream) · ↓\(location.status.behind) ↑\(location.status.ahead)")
                }
                let count = location.status.changedPathCount
                linkRow(UIText(.sessionUncommitted), UIText(.sessionModifiedFiles(count: count)), hint: UIText(.sessionOpensInTheGitScreen)) {
                    Task { await model.openGit(for: sessionID) }
                }
            }
            if let changes = loader.changes {
                linkRow(UIText(.sessionSinceTheStart), .joined([TurnFilesPresentation.count(changes.files), .verbatim("+\(changes.additions) −\(changes.deletions)")]),
                        hint: UIText(.sessionOpensTheSessionChanges)) {
                    model.workspaceSheet = .changes(sessionID, .session)
                }
            }
            if let pr = session.linkedPullRequest?.pullRequest {
                if let url = pr.url {
                    linkRow(UIText(.commonPullRequest), .verbatim("#\(pr.number) \(pr.title)"), hint: UIText(.sessionOpensInTheBrowser)) { openURL(url) }
                } else { row(UIText(.commonPullRequest), .verbatim("#\(pr.number) \(pr.title)")) }
            }
        }
    }

    // MARK: Itens citados

    @ViewBuilder private func referencesSection(_ details: SessionDetails) -> some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            sectionTitle(UIText(.sessionGitHubAndAzureDevOps))
            if details.userReferences.isEmpty && details.agentReferences.isEmpty { note(UIText(.sessionNoItemsMentionedInTheConversation)) }
            references(UIText(.sessionMentionedByYou), details.userReferences)
            references(UIText(.sessionMentionedByTheAgent), details.agentReferences)
        }
    }

    @ViewBuilder private func references(_ title: UIText, _ items: [SessionReference]) -> some View {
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
                IconButton(symbol: "arrow.up.right", label: UIText(.sessionOpenLabelInTheBrowser(label: item.label)), size: 28, iconSize: 12) { openURL(url) }
                    .help(url.absoluteString)
            } else {
                Text(UIText(.sessionConnectAzureDevOpsToOpen)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            }
        }
    }

    // MARK: Agente, atividade e uso

    private func agentSection(_ session: AgentSession) -> some View {
        section(UIText(.sessionAgent)) {
            row(UIText(.sessionAgent), model.agentShortName(session.selection.providerID))
            if let account = model.sessions.accountLabel(session.selection.account) { row(UIText(.commonAccount), UIText(account)) }
            row(UIText(.sessionModel), modelText(session))
            row(UIText(.sessionReasoning), (session.runtimeInfo?.effort ?? session.selection.effort).map(EffortLabel.text) ?? UIText(.sessionModelDefault))
            row(UIText(.sessionSpeed), (session.runtimeInfo?.speed ?? session.selection.speed).map(SpeedLabel.text) ?? UIText(.commonDefault))
            row(UIText(.sessionPermissions), session.runtimeInfo?.permissionDescription.map(KnownName.permission) ?? UIText(.sessionAgentDefault))
            if let folder = session.runtimeInfo?.workingDirectory ?? session.workingDirectory { row(UIText(.sessionAgentFolder), folder) }
            if let version = session.runtimeInfo?.cliVersion { row(UIText(.sessionCliVersion), version) }
            if session.runtimeInfo == nil { note(UIText(.sessionTheEffectiveValuesAppearAfterThe)) }
        }
    }

    private func modelText(_ session: AgentSession) -> UIText {
        let requested = model.sessions.model(for: session.selection)?.displayName ?? session.selection.modelID
        guard let effective = session.runtimeInfo?.model, effective != session.selection.modelID else { return KnownName.model(requested) }
        return UIText { text in .sessionModelRequested(effective: effective, requested: text(KnownName.model(requested))) }
    }

    private func activitySection(_ session: AgentSession, _ details: SessionDetails) -> some View {
        section(UIText(.sessionActivity)) {
            row(UIText(.sessionCreated), Self.date(session.createdAt))
            row(UIText(.sessionLastChange), Self.date(details.updatedAt))
            if let duration = details.lastTurnDuration { row(UIText(.sessionLastTurn), DurationFormat.text(duration)) }
            row(UIText(.commonMessages), UIText(.sessionUserMessagesFromYouAgentMessagesFromThe(userMessages: "\(details.userMessages)", agentMessages: "\(details.agentMessages)")))
            if details.commands > 0 { row(UIText(.sessionCommands), "\(details.commands)") }
            if !session.subagents.isEmpty { row(UIText(.sessionSubagents), "\(session.subagents.count)") }
            if let goal = session.goal { row(UIText(.sessionGoal), .joined([.verbatim(goal.objective), .joined([.verbatim("("), UIText(goal.status.label), .verbatim(")")], separator: "")], separator: " ")) }
            if let error = session.lastError { row(UIText(.commonError), UIText(error.shownText)) }
            if let snoozed = session.snoozedUntil { row(UIText(.sessionSnoozedUntil), Self.date(snoozed)) }
            if let archived = session.archivedAt { row(UIText(.sessionArchived), Self.date(archived)) }
            if let delegation = session.delegation {
                linkRow(UIText(.sessionSourceSession), .verbatim(delegation.parentTitle), hint: UIText(.sessionOpensTheSession)) {
                    dismiss()
                    model.openSession(delegation.parentSessionID)
                }
            }
        }
    }

    private func usageSection(_ details: SessionDetails) -> some View {
        section(UIText(.sessionUsage)) {
            let usage = details.usage
            if let context = details.contextUsage.flatMap(TokenFormat.context) { row(UIText(.sessionContext), UIText(context)) }
            if usage.totalTokens > 0 {
                row(UIText(.sessionTokens), .tokens(usage.totalTokens))
                row(UIText(.sessionInput), .tokens(usage.inputTokens))
                row(UIText(.sessionOutput), .tokens(usage.outputTokens))
                if usage.cachedInputTokens > 0 { row(UIText(.sessionReadFromCache), .tokens(usage.cachedInputTokens)) }
                if usage.cacheWriteTokens > 0 { row(UIText(.sessionWrittenToCache), .tokens(usage.cacheWriteTokens)) }
            }
            if let cost = usage.costUSD { row(UIText(.sessionEstimatedCost), .cost(cost)) }
            linkRow(UIText(.sessionAllSessions), UIText(.sessionViewUsage), hint: UIText(.sessionOpensTheUsageScreen)) {
                dismiss()
                model.connectors.navigate(to: .usage)
            }
        }
    }

    // MARK: Peças

    private static func date(_ date: Date) -> UIText {
        .date(date, Date.FormatStyle(date: .abbreviated, time: .shortened))
    }

    private func sectionTitle(_ title: UIText) -> some View {
        Text(title).type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
    }

    private func section<Rows: View>(_ title: UIText, @ViewBuilder rows: () -> Rows) -> some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            sectionTitle(title)
            rows()
        }
    }

    private func note(_ text: UIText) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
    }

    private func label(_ text: UIText) -> some View {
        Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).frame(width: 128, alignment: .leading)
    }

    private func row(_ title: UIText, _ value: String) -> some View { row(title, .verbatim(value)) }

    private func row(_ title: UIText, _ value: UIText) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Size.space3) {
            label(title)
            Text(value).type(Typo.body).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
    }

    private func linkRow(_ title: UIText, _ value: UIText, hint: UIText, action: @escaping @MainActor () -> Void) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Size.space3) {
            label(title)
            Button(value, action: action)
                .buttonStyle(WSButtonStyle(variant: .link))
                .help(hint)
                .accessibilityHint(hint)
        }
    }
}
