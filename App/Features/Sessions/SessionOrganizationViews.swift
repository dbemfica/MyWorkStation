import SwiftUI
import Domain
import Application

/// Busca e filtros da lista de sessões: texto, agente, projeto e estado.
struct SessionFilterBar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        HStack(spacing: Size.space1) {
            HStack(spacing: Size.space1) {
                Image(systemName: "magnifyingglass").font(.system(size: Size.iconSmall)).foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)
                TextField(UIText(.sessionSearchSessions), text: $model.sessionFilter.text)
                    .textFieldStyle(.plain)
                    .type(Typo.body)
                    .accessibilityIdentifier("sessions.search")
                if !model.sessionFilter.text.isEmpty {
                    IconButton(symbol: "xmark.circle.fill", label: UIText(.sessionClearSearch), size: 20) { model.sessionFilter.text = "" }
                }
            }
            .padding(.horizontal, Size.space2)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.hover))

            Menu {
                Picker(UIText(.sessionAgent), selection: $model.sessionFilter.providerID) {
                    Text(UIText(.sessionAllAgents)).tag(ConnectorID?.none)
                    ForEach(model.agentDescriptors, id: \.id) { Text($0.displayName).tag(ConnectorID?.some($0.id)) }
                }
                Picker(UIText(.sessionProject), selection: $model.sessionFilter.project) {
                    Text(UIText(.sessionAllProjects)).tag(String?.none)
                    ForEach(projectNames, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                Menu(UIText(.sessionStatus)) {
                    ForEach(SessionStatus.allCases, id: \.self) { status in
                        Toggle(status.label, isOn: Binding(
                            get: { model.sessionFilter.statuses.contains(status) },
                            set: { on in
                                if on { model.sessionFilter.statuses.insert(status) } else { model.sessionFilter.statuses.remove(status) }
                            }))
                    }
                }
                Divider()
                Toggle(UIText(.sessionShowSnoozed), isOn: $model.sessionFilter.showSnoozed)
                Toggle(UIText(.sessionShowArchived), isOn: $model.sessionFilter.showArchived)
                if model.sessionFilter.isActive {
                    Divider()
                    Button(UIText(.sessionClearFilters)) { model.sessionFilter = SessionFilter() }
                }
            } label: {
                Image(systemName: model.sessionFilter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .clickableCursor()
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .help(UIText(.sessionFilterSessions))
            .accessibilityLabel(UIText(.sessionFilterSessions))
        }
    }

    private var projectNames: [String] {
        Array(Set(model.sessions.infos.map(\.project))).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }
}

/// Ações de organização no menu de contexto de uma sessão.
struct SessionOrganizationMenu: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    var body: some View {
        if session.archivedAt != nil {
            Button(UIText(.sessionRestoreFromArchive)) { model.sessions.unarchive(session.id) }
        } else {
            Button(UIText(.sessionArchive)) { model.sessions.archive(session.id) }
        }
        if session.isSnoozed(at: Date()) {
            Button(UIText(.sessionCancelSnooze)) { model.sessions.unsnooze(session.id) }
        } else {
            Menu(UIText(.sessionSnooze)) {
                ForEach(model.snoozeOptions(), id: \.label) { option in
                    Button(option.label) {
                        model.sessions.snooze(session.id, until: option.date)
                        model.showToast(UIText { [date = option.date] text in .sessionSnoozedToast(date: text(.date(date, .dateTime.day().month(.abbreviated).year().hour().minute()))) })
                    }
                }
            }
        }
        Button(UIText(.sessionMarkAsDone)) { model.sessions.markDone(session.id) }
        Toggle(UIText(SessionCompletionRule.pullRequestMerged.label), isOn: Binding(
            get: { session.completionRule == .pullRequestMerged },
            set: { model.sessions.setCompletionRule(session.id, $0 ? .pullRequestMerged : nil) }))

        let agents = model.helperAgents(for: session)
        let hasDraft = model.sessions.projection(session.id)?.hasDraft == true
        Divider()
        Menu(UIText(.sessionRunDraftInParallel)) {
            Button(UIText(.sessionInAllConnectedAgents)) {
                model.requestParallel(session.id)
            }
            .disabled(!model.canRunInAllAgents(session.id))
            ForEach(agents, id: \.selection) { agent in
                let provider = agent.selection.providerID
                Button(UIText { [label = model.parallelLabel(provider, in: session.id)] text in .sessionAlsoIn(agent: text(label)) }) {
                    model.requestParallel(session.id, providers: [session.selection.providerID, provider])
                }
            }
        }
        .disabled(!hasDraft)
        Button(UIText(.sessionRunDraftInTheBackground)) {
            if model.sessions.startInBackground(session.id) != nil {
                model.showToast(UIText(.sessionRunStartedInTheBackgroundYoull))
            }
        }
        .disabled(!hasDraft)
        Menu(UIText(.sessionDelegateDraftTo)) {
            ForEach(agents.filter { $0.selection.providerID != session.selection.providerID }, id: \.selection) { agent in
                Button(agent.name) {
                    if model.sessions.delegate(from: session.id, to: agent.selection, task: model.sessions.session(session.id)?.draft ?? "") != nil {
                        model.sessions.updateDraft(session.id, "")
                        model.showToast(UIText { [name = agent.name] text in .sessionTaskDelegatedTo(agent: text(name)) })
                    }
                }
            }
        }
        .disabled(!hasDraft)
        let siblings = model.sessions.parallelSiblings(of: session.id)
        if !siblings.isEmpty {
            Menu(UIText(.sessionLinkedRuns)) {
                ForEach(siblings) { sibling in
                    Button(UIText.joined([UIText(sibling.titleText), model.agentLabel(sibling.selection.account)])) { model.openSession(sibling.id) }
                }
            }
        }
        if let delegation = session.delegation {
            Button(UIText(.sessionOpenSourceSessionParentTitle(parentTitle: delegation.parentTitle))) { model.openSession(delegation.parentSessionID) }
        }
    }
}
