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
                TextField("Buscar sessões", text: $model.sessionFilter.text)
                    .textFieldStyle(.plain)
                    .type(Typo.body)
                    .accessibilityIdentifier("sessions.search")
                if !model.sessionFilter.text.isEmpty {
                    IconButton(symbol: "xmark.circle.fill", label: "Limpar busca", size: 20) { model.sessionFilter.text = "" }
                }
            }
            .padding(.horizontal, Size.space2)
            .frame(height: 28)
            .background(RoundedRectangle(cornerRadius: 8).fill(Palette.hover))

            Menu {
                Picker("Agente", selection: $model.sessionFilter.providerID) {
                    Text("Todos os agentes").tag(ConnectorID?.none)
                    ForEach(model.agentDescriptors, id: \.id) { Text($0.displayName).tag(ConnectorID?.some($0.id)) }
                }
                Picker("Projeto", selection: $model.sessionFilter.project) {
                    Text("Todos os projetos").tag(String?.none)
                    ForEach(projectNames, id: \.self) { Text($0).tag(String?.some($0)) }
                }
                Menu("Estado") {
                    ForEach(SessionStatus.allCases, id: \.self) { status in
                        Toggle(status.label, isOn: Binding(
                            get: { model.sessionFilter.statuses.contains(status) },
                            set: { on in
                                if on { model.sessionFilter.statuses.insert(status) } else { model.sessionFilter.statuses.remove(status) }
                            }))
                    }
                }
                Divider()
                Toggle("Mostrar adiadas", isOn: $model.sessionFilter.showSnoozed)
                Toggle("Mostrar arquivadas", isOn: $model.sessionFilter.showArchived)
                if model.sessionFilter.isActive {
                    Divider()
                    Button("Limpar filtros") { model.sessionFilter = SessionFilter() }
                }
            } label: {
                Image(systemName: model.sessionFilter.isActive ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
            }
            .clickableCursor()
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 28, height: 28)
            .help("Filtrar sessões")
            .accessibilityLabel("Filtrar sessões")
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
            Button("Restaurar da lista de arquivadas") { model.sessions.unarchive(session.id) }
        } else {
            Button("Arquivar") { model.sessions.archive(session.id) }
        }
        if session.isSnoozed(at: Date()) {
            Button("Cancelar adiamento") { model.sessions.unsnooze(session.id) }
        } else {
            Menu("Adiar") {
                ForEach(model.snoozeOptions(), id: \.label) { option in
                    Button(option.label) {
                        model.sessions.snooze(session.id, until: option.date)
                        model.showToast("Sessão adiada. Ela volta à lista \(option.date.formatted(date: .abbreviated, time: .shortened)).")
                    }
                }
            }
        }
        Button("Concluir") { model.sessions.markDone(session.id) }
        Toggle(SessionCompletionRule.pullRequestMerged.label, isOn: Binding(
            get: { session.completionRule == .pullRequestMerged },
            set: { model.sessions.setCompletionRule(session.id, $0 ? .pullRequestMerged : nil) }))

        let agents = model.agentDefaultSelections
        let hasDraft = model.sessions.projection(session.id)?.hasDraft == true
        Divider()
        Menu("Executar rascunho em paralelo") {
            Button("Em todos os agentes conectados") {
                let ids = model.sessions.startParallel(session.id, selections: agents.map(\.selection))
                model.showToast("\(ids.count) execuções iniciadas em sessões ligadas.")
            }
            .disabled(agents.count < 2)
            ForEach(agents, id: \.selection) { agent in
                Button("Também em \(agent.name)") {
                    model.sessions.startParallel(session.id, selections: [session.selection, agent.selection])
                }
            }
        }
        .disabled(!hasDraft)
        Button("Executar rascunho em segundo plano") {
            if model.sessions.startInBackground(session.id) != nil {
                model.showToast("Execução iniciada em segundo plano. Você recebe um aviso ao terminar.")
            }
        }
        .disabled(!hasDraft)
        Menu("Delegar rascunho a") {
            ForEach(agents.filter { $0.selection.providerID != session.selection.providerID }, id: \.selection) { agent in
                Button(agent.name) {
                    if model.sessions.delegate(from: session.id, to: agent.selection, task: model.sessions.session(session.id)?.draft ?? "") != nil {
                        model.sessions.updateDraft(session.id, "")
                        model.showToast("Tarefa delegada a \(agent.name). O resultado volta para esta sessão.")
                    }
                }
            }
        }
        .disabled(!hasDraft)
        let siblings = model.sessions.parallelSiblings(of: session.id)
        if !siblings.isEmpty {
            Menu("Execuções ligadas") {
                ForEach(siblings) { sibling in
                    Button("\(sibling.title) · \(model.agentShortName(sibling.selection.providerID))") { model.openSession(sibling.id) }
                }
            }
        }
        if let delegation = session.delegation {
            Button("Abrir sessão de origem (\(delegation.parentTitle))") { model.openSession(delegation.parentSessionID) }
        }
    }
}

struct SubagentRef: Identifiable, Hashable {
    let session: SessionID
    let subagent: String
    var id: String { "\(session)-\(subagent)" }
}

/// Subagente aberto só para leitura: a atividade dele e as aprovações pendentes.
struct SubagentSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let ref: SubagentRef

    var body: some View {
        let view = model.sessions.session(ref.session)?.subagentView(ref.subagent)
        VStack(alignment: .leading, spacing: Size.space3) {
            HStack {
                VStack(alignment: .leading, spacing: Size.space1) {
                    Text(view?.title ?? "Subagente").type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                    Text("Subagente · só leitura · \(view?.status.label ?? "")").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
                Spacer()
                Button("Fechar") { dismiss() }.buttonStyle(WSButtonStyle(variant: .secondary))
            }
            if let view, let parent = model.sessions.session(ref.session) {
                ScrollView {
                    VStack(alignment: .leading, spacing: Size.space2) {
                        if view.activities.isEmpty {
                            EmptyState(message: "Sem atividade registrada.",
                                       detail: "O agente informa as ações do subagente quando o provedor as envia.")
                        }
                        ForEach(view.activities) { ActivityRow(item: $0) }
                        ForEach(view.pendingApprovals) { approval in
                            ApprovalCard(sessionID: ref.session, approval: approval, subagentName: parent.subagentName(for: approval.subagentID))
                        }
                    }
                }
            } else {
                EmptyState(message: "O subagente não está mais disponível.")
            }
        }
        .padding(Size.space4)
        .frame(minWidth: 480, minHeight: 360)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Subagente \(view?.title ?? "")")
    }
}
