import SwiftUI
import AppKit
import Domain
import Application

extension ActivityItem.Kind {
    var symbol: String {
        switch self {
        case .command: "terminal"
        case .fileChange: "doc.badge.ellipsis"
        case .search: "magnifyingglass"
        case .toolCall: "wrench.and.screwdriver"
        case .mcpToolCall: "puzzlepiece.extension"
        case .webSearch: "globe"
        case .imageGeneration: "photo"
        case .reasoning: "brain"
        case .plan: "checklist"
        }
    }
    var label: String {
        switch self {
        case .command: "Comando"
        case .fileChange: "Alteração de arquivo"
        case .search: "Busca"
        case .toolCall: "Ferramenta"
        case .mcpToolCall: "Ferramenta MCP"
        case .webSearch: "Busca na web"
        case .imageGeneration: "Geração de imagem"
        case .reasoning: "Raciocínio"
        case .plan: "Plano"
        }
    }
}

extension ActivityItem.State {
    var label: String {
        switch self {
        case .running: "Em execução"
        case .completed: "Concluído"
        case .failed: "Falhou"
        case .declined: "Interrompido"
        }
    }
    var symbol: String {
        switch self {
        case .running: "circle.dotted.circle"
        case .completed: "checkmark.circle.fill"
        case .failed: "xmark.octagon.fill"
        case .declined: "minus.circle.fill"
        }
    }
    var tone: Tone {
        switch self {
        case .running: .busy
        case .completed: .good
        case .failed: .error
        case .declined: .neutral
        }
    }
}

enum DurationFormat {
    static func text(_ seconds: TimeInterval) -> String {
        if seconds < 1 { return "\(Int((seconds * 1000).rounded())) ms" }
        if seconds < 60 { return String(format: "%.1f s", seconds).replacingOccurrences(of: ".", with: ",") }
        return "\(Int(seconds) / 60) min \(Int(seconds) % 60) s"
    }
}

/// Ações do agente, subagentes e arquivos alterados de um trecho da conversa, em grupos recolhíveis independentes.
struct ActivityGroupsView: View {
    let items: [ActivityItem]
    /// Nome do subagente de cada atividade, quando não é o agente principal.
    var subagentName: (String?) -> String? = { _ in nil }
    var subagents: [ConversationTurn.Subagent] = []
    /// Conversa de onde as linhas abertas leem a saída, que chega em trechos.
    var timeline: SessionTimeline?
    var copyFile: ((PatchFile) -> Void)?
    @State private var activityFiles = ActivityFiles()

    var body: some View {
        let groups = ActivityGroups(items: items, files: activityFiles.files(in: items), subagents: subagents)
        VStack(alignment: .leading, spacing: 0) {
            // A identidade é o tipo do grupo: ele continua aberto quando outro grupo surge.
            ForEach(groups.order, id: \.self) { kind in
                switch kind {
                case .actions: actions(groups.actions)
                case .subagents: subagentGroup(groups.subagents)
                case .files: files(groups)
                }
            }
        }
    }

    @ViewBuilder private func actions(_ actions: [ActivityItem]) -> some View {
        if let current = ActivityGroupPresentation.current(in: actions) {
            CollapsibleActivityGroup(header: ActivityGroupPresentation.header(for: actions), title: current.title,
                                     isCode: current.kind == .command,
                                     label: "Ações do agente: \(TimelineBlocks.summary(actions))",
                                     value: current.title) {
                ActivityRows(items: actions, subagentName: subagentName, timeline: timeline)
            }
        }
    }

    private func subagentGroup(_ entries: [ActivityGroups.SubagentActions]) -> some View {
        let title = SubagentGroupPresentation.title(subagents)
        return CollapsibleActivityGroup(header: SubagentGroupPresentation.header(subagents), title: title,
                                        label: "Subagentes: \(title)") {
            ForEach(entries) { entry in
                SubagentActivityRow(subagent: entry.subagent, items: entry.items, timeline: timeline)
                if entry.id != entries.last?.id {
                    Rectangle().fill(Palette.separator.opacity(0.5)).frame(height: 1)
                }
            }
        }
    }

    private func files(_ groups: ActivityGroups) -> some View {
        let count = TurnFilesPresentation.count(groups.fileCount)
        return CollapsibleActivityGroup(header: ActivityGroupPresentation.header(for: groups.fileChanges),
                                        title: "\(count) \(groups.fileCount == 1 ? "alterado" : "alterados")",
                                        label: "Arquivos alterados: \(count)") {
            ForEach(groups.files) { file in
                TurnFileRow(file: file, onCopy: copyFile.map { copy in { copy(file) } })
            }
            ActivityRows(items: groups.fileChanges, subagentName: subagentName, timeline: timeline)
        }
    }
}

/// Grupos de um trecho do turno.
struct TurnSegmentActivityView: View {
    @Environment(AppModel.self) private var model
    let segment: ConversationTurn.Segment
    let timeline: SessionTimeline
    let projection: SessionProjection

    var body: some View {
        ActivityGroupsView(items: segment.activities, subagentName: { projection.thread.subagentName(for: $0) },
                           subagents: segment.subagents, timeline: timeline,
                           copyFile: { file in Task { await model.copyTurnFile(file.path, prompt: segment.promptID, in: projection.id) } })
    }
}

/// Total de arquivos alterados, no fim do turno. Lê o diff do ponto de restauração depois que o turno termina.
struct TurnFilesView: View {
    @Environment(AppModel.self) private var model
    @Environment(LateContent.self) private var late: LateContent?
    let turn: ConversationTurn
    let projection: SessionProjection
    @State private var checkpointFiles: [PatchFile] = []
    @State private var activityFiles = ActivityFiles()

    private var checkpoint: FileCheckpoint? {
        guard !model.preferences.hideToolCalls, let promptID = turn.promptID,
              let point = projection.thread.checkpoint(for: promptID), point.after != nil else { return nil }
        return point
    }

    var body: some View {
        let files = TurnFilesPresentation.files(of: turn, checkpoint: checkpointFiles) { activityFiles.files(in: turn.activities) }
        VStack(alignment: .leading, spacing: 0) {
            if !model.preferences.hideToolCalls, !files.isEmpty {
                let count = TurnFilesPresentation.count(files.count)
                CollapsibleActivityGroup(header: ActivityGroupPresentation.header(for: []),
                                         title: "Alterações deste turno · \(count)",
                                         label: "Arquivos alterados: \(count)", value: "Total do turno") {
                    ForEach(files) { file in
                        TurnFileRow(file: file) {
                            Task { await model.copyTurnFile(file.path, prompt: turn.promptID, in: projection.id) }
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        // Sem arquivos, a linha não deixa espaço vazio na conversa.
        .padding(.top, files.isEmpty ? -Size.conversationGap : 0)
        .onChange(of: checkpointFiles) { late?.turnFilesArrived() }
        .task(id: checkpoint) {
            let known = checkpoint.flatMap { model.workspace.loadedTurnFiles(projection.id, $0.messageID) }
            if checkpointFiles != known ?? [] { checkpointFiles = known ?? [] }
            guard let checkpoint, known == nil else { return }
            let files = try? await model.workspace.changes(projection.id, .turn(checkpoint.messageID))
            guard !Task.isCancelled else { return }
            if let files, files != checkpointFiles { checkpointFiles = files }
        }
    }
}

/// Grupo recolhível da conversa. Começa recolhido e só abre ou fecha pelo clique, mesmo quando chegam novas ações.
private struct CollapsibleActivityGroup<Content: View>: View {
    let header: ActivityGroupPresentation.Header
    let title: String
    var isCode = false
    let label: String
    var value: String?
    @ViewBuilder let content: () -> Content
    @State private var isExpanded = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Button {
                withAnimation(reduceMotion ? nil : .easeOut(duration: Tokens.Motion.transition)) { isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.right").font(.system(size: 12, weight: .medium))
                        .frame(width: 12)
                        .rotationEffect(.degrees(isExpanded ? 90 : 0))
                        .foregroundStyle(Palette.textSecondary)
                    // Largura fixa: a troca entre progresso e concluído não desloca o título.
                    Group {
                        if let symbol = header.symbol {
                            StatusGlyph(symbol: symbol, tone: header.tone.calm)
                        } else {
                            ProgressView().controlSize(.mini).tint(Palette.accent)
                        }
                    }
                    .frame(width: 16)
                    // Sem isto, o indicador de progresso tira do cabeçalho o papel de botão.
                    .accessibilityHidden(true)
                    titleText.foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .frame(minHeight: Size.controlMinHeight)
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing(radius: 6)
            .help(title)
            .accessibilityLabel(label)
            .accessibilityValue([isExpanded ? "Expandido" : "Recolhido", value].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(isExpanded ? "Recolher" : "Expandir")

            if isExpanded {
                VStack(alignment: .leading, spacing: Size.space1) { content() }
                    .padding(.leading, Size.space4)
                    .padding(.vertical, Size.space1)
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var titleText: some View {
        if isCode {
            Text(title).type(Typo.codeBlock, monospaced: true).modifier(CenteredLine(style: Typo.codeBlock))
        } else {
            Text(title).type(Typo.activity).modifier(CenteredLine(style: Typo.activity))
        }
    }
}

/// Um subagente: nome, ação atual, contagem e estado; expandido, as ações dele.
private struct SubagentActivityRow: View {
    let subagent: ConversationTurn.Subagent
    let items: [ActivityItem]
    let timeline: SessionTimeline?
    @State private var expanded = false

    private var status: SessionStatus { subagent.info.status }
    private var current: ActivityItem? { status.isActive ? ActivityGroupPresentation.current(in: items) : nil }

    var body: some View {
        let _ = BodyCounter.hit("SubagentActivityRow")
        let detail = SubagentGroupPresentation.detail(subagent, actions: items.count)
        VStack(alignment: .leading, spacing: Size.space1) {
            Button {
                if !items.isEmpty { expanded.toggle() }
            } label: {
                HStack(spacing: Size.space2) {
                    // Sem ações não há o que abrir; o espaço fica para alinhar os nomes.
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .medium)).frame(width: 10)
                        .rotationEffect(.degrees(expanded ? 90 : 0)).foregroundStyle(Palette.textSecondary)
                        .opacity(items.isEmpty ? 0 : 1)
                    Image(systemName: "person.2").font(.system(size: Size.iconSmall)).foregroundStyle(Palette.textSecondary)
                        .frame(width: 18)
                    Text(subagent.info.title).type(Typo.activity).modifier(CenteredLine(style: Typo.activity))
                        .foregroundStyle(Palette.text).lineLimit(1).layoutPriority(1)
                    if let current {
                        Text(current.title).type(Typo.caption, monospaced: current.kind == .command)
                            .foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: Size.space2)
                    if !detail.isEmpty {
                        Text(detail).type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit()
                            .fixedSize().layoutPriority(2)
                    }
                    if status.isActive { ProgressView().controlSize(.mini).accessibilityHidden(true) } else {
                        StatusGlyph(symbol: status.symbol, tone: status.tone.calm)
                    }
                }
                .contentShape(Rectangle())
                .frame(minHeight: 24)
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing(radius: 4)
            .help(subagent.info.title)
            .accessibilityLabel("Subagente: \(subagent.info.title)")
            .accessibilityValue([status.label, detail.isEmpty ? nil : detail, current?.title].compactMap { $0 }.joined(separator: ", "))
            .accessibilityHint(items.isEmpty ? "" : expanded ? "Recolher ações" : "Mostrar ações")

            if expanded {
                VStack(alignment: .leading, spacing: Size.space1) {
                    ActivityRows(items: items, subagentName: { _ in nil }, timeline: timeline)
                }
                .padding(.leading, 36)
                .padding(.bottom, Size.space1)
            }
        }
    }
}

private struct ActivityRows: View {
    let items: [ActivityItem]
    let subagentName: (String?) -> String?
    let timeline: SessionTimeline?

    var body: some View {
        ForEach(items) { item in
            LiveActivityRow(item: item, node: timeline?.activity(item.id), subagentName: subagentName(item.subagentID))
            if item.id != items.last?.id {
                Rectangle().fill(Palette.separator.opacity(0.5)).frame(height: 1)
            }
        }
    }
}

/// Linha ligada ao nó da atividade: a saída que chega refaz só esta linha.
private struct LiveActivityRow: View {
    let item: ActivityItem
    let node: ActivityNode?
    let subagentName: String?

    var body: some View { ActivityRow(item: node?.item ?? item, subagentName: subagentName) }
}

/// Uma ação: título, estado e, expandida, entrada, saída, código de saída e duração.
struct ActivityRow: View {
    let item: ActivityItem
    var subagentName: String?
    @Environment(AppModel.self) private var model
    @Environment(\.fontPreferences) private var fonts
    @State private var expanded = false

    private var presentation: ActivityRowPresentation { ActivityRowPresentation(item: item) }

    private var visibleInput: String? {
        if (item.kind == .toolCall || item.kind == .mcpToolCall) && item.previewImage == nil { return nil }
        return item.input.flatMap { $0.isEmpty ? nil : $0 }
    }

    private var hasDetail: Bool {
        item.kind == .command || visibleInput != nil || !item.output.isEmpty || item.exitCode != nil
            || (item.kind != .imageGeneration && item.previewImage != nil)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Button {
                if hasDetail { expanded.toggle() }
            } label: {
                HStack(spacing: Size.space2) {
                    Image(systemName: item.kind.symbol).font(.system(size: Size.iconSmall)).foregroundStyle(Palette.textSecondary)
                        .frame(width: 16)
                    if let subagentName {
                        Text(subagentName).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
                            .padding(.horizontal, Size.space1)
                            .background(Capsule().fill(Palette.hover))
                    }
                    Text(item.title)
                        .type(item.kind == .command ? Typo.codeBlock : Typo.activity, monospaced: item.kind == .command)
                        .modifier(CenteredLine(style: item.kind == .command ? Typo.codeBlock : Typo.activity))
                        .foregroundStyle(Palette.text).lineLimit(expanded ? 4 : 1).truncationMode(.middle)
                    Spacer(minLength: Size.space2)
                    if let duration = item.duration {
                        Text(DurationFormat.text(duration)).type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit()
                    }
                    if item.state == .running { ProgressView().controlSize(.mini).accessibilityHidden(true) } else {
                        StatusGlyph(symbol: item.state.symbol, tone: presentation.statusTone.calm)
                    }
                }
                .contentShape(Rectangle())
                .frame(minHeight: 24)
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing(radius: 4)
            .help(item.title)
            .accessibilityLabel("\(subagentName.map { "Subagente \($0), " } ?? "")\(item.kind.label): \(item.title)")
            .accessibilityValue(accessibilityValue)
            .accessibilityHint(hasDetail ? (expanded ? "Recolher detalhes" : "Mostrar detalhes") : "")

            if expanded {
                VStack(alignment: .leading, spacing: Size.space2) {
                    if item.kind == .command { detail(title: "Comando", text: item.title) }
                    if let input = visibleInput {
                        detail(title: item.kind == .command ? "Pasta" : "Entrada", text: input)
                    }
                    if !item.output.isEmpty {
                        outputDetail(title: item.kind == .fileChange ? "Alterações" : "Saída", text: item.output)
                        if item.outputTruncated {
                            Text("Saída truncada em 64 KiB.").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    // A imagem gerada já aparece na conversa, fora das ações.
                    if item.kind != .imageGeneration, let data = item.previewImage {
                        if let size = ThumbnailStore.shared.size(of: data) {
                            PreviewImage(data: data, size: size, box: CGSize(width: 360, height: 240))
                                .accessibilityLabel("Imagem gerada pela ferramenta")
                                .imageActions(openLabel: "Abrir imagem da ferramenta", open: {
                                    model.imagePreview = ImagePreview(title: item.title, source: .local(.data(data)))
                                }, copyLabel: "Copiar imagem da ferramenta", copy: {
                                    model.showToast(model.conversationActions.copyImage(.image(data)))
                                })
                        } else {
                            Text("Prévia da imagem indisponível.").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    if let exitLabel = presentation.exitLabel {
                        Text(exitLabel).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    }
                }
                .padding(.leading, 24)
                .padding(.bottom, Size.space2)
            }
        }
    }

    private var accessibilityValue: String {
        var parts = [item.state.label]
        if let code = item.exitCode { parts.append("código de saída \(code)") }
        if let duration = item.duration { parts.append(DurationFormat.text(duration)) }
        return parts.joined(separator: ", ")
    }

    private func detail(title: String, text: String) -> some View {
        detail(title: title, text: text) {
            ScrollView {
                Text(text)
                    .type(Typo.codeBlock, monospaced: true)
                    .foregroundStyle(Palette.text)
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(maxHeight: 220)
        }
    }

    /// A saída cresce enquanto o comando roda: usa o visor que só escreve o trecho novo.
    private func outputDetail(title: String, text: String) -> some View {
        detail(title: title, text: text) {
            OutputTextView(text: text,
                           style: OutputTextStyle(size: fonts.pointSize(base: Typo.codeBlock.size),
                                                  lineHeight: Typo.codeBlock.lineHeight(for: fonts)),
                           label: title, maxHeight: 220)
        }
    }

    private func detail(title: String, text: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Size.space2) {
                Text(title).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
                IconButton(symbol: "document.on.document", label: "Copiar \(title.lowercased())", size: 24) {
                    model.showToast(model.conversationActions.copyText(text))
                }
            }
            content()
                .padding(Size.space2)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
        }
    }
}

/// Plano do agente, com o estado de cada passo. Recolhe quando todos os passos terminam.
struct PlanCard: View {
    let plan: AgentPlan
    let projection: SessionProjection
    /// Escolha do usuário; sem ela, o plano concluído fica recolhido.
    @State private var expanded: Bool?

    var body: some View {
        let _ = BodyCounter.hit("PlanCard")
        let isExpanded = expanded ?? !plan.isComplete
        VStack(alignment: .leading, spacing: Size.space2) {
            Button { expanded = !isExpanded } label: {
                HStack(spacing: Size.space2) {
                    Image(systemName: plan.isComplete ? "checkmark.circle.fill" : "checklist")
                        .foregroundStyle(plan.isComplete ? Tone.good.foreground : Palette.textSecondary)
                    Text("Plano do agente").type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                    Text("\(plan.completedCount) de \(plan.steps.count)").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    Spacer(minLength: 0)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel("Plano do agente, \(plan.completedCount) de \(plan.steps.count) concluídos")
            .accessibilityValue(isExpanded ? "aberto" : "recolhido")
            if isExpanded {
                if let explanation = plan.explanation, !explanation.isEmpty {
                    Text(explanation).type(Typo.body).foregroundStyle(Palette.text)
                }
                ForEach(Array(plan.steps.enumerated()), id: \.offset) { _, step in row(step) }
            }
        }
        .padding(Size.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusSurface).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
    }

    private func row(_ step: AgentPlan.Step) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Size.space2) {
            Group {
                // Com o turno parado, nada está em andamento: o passo fica com o símbolo fixo.
                if step.status == .inProgress, projection.isRunning {
                    ProgressView().controlSize(.mini)
                } else {
                    Image(systemName: step.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(step.tone.foreground)
                }
            }
            .frame(width: 14)
            .accessibilityHidden(true)
            Text(step.text).type(Typo.body)
                .foregroundStyle(step.status == .inProgress ? Palette.text : Palette.textSecondary)
                .strikethrough(step.status == .completed, color: Palette.textSecondary)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(step.text), \(step.label)")
    }
}

extension AgentPlan.Step {
    var symbol: String {
        switch status {
        case .pending: "circle"
        case .inProgress: "circle.lefthalf.filled"
        case .completed: "checkmark.circle.fill"
        }
    }
    var tone: Tone {
        switch status {
        case .pending: .neutral
        case .inProgress: .busy
        case .completed: .good
        }
    }
    var label: String {
        switch status {
        case .pending: "pendente"
        case .inProgress: "em andamento"
        case .completed: "concluído"
        }
    }
}

/// Medidor da janela de contexto (anel), com o valor em texto para VoiceOver e dica.
struct ContextMeter: View {
    let usage: TokenUsage
    var body: some View {
        if let fraction = usage.contextFraction, let text = TokenFormat.context(usage) {
            ZStack {
                Circle().stroke(Palette.separator, lineWidth: 3)
                Circle().trim(from: 0, to: fraction)
                    .stroke(fraction > 0.85 ? Palette.warning : Palette.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                    .rotationEffect(.degrees(-90))
            }
            .frame(width: 16, height: 16)
            .frame(width: Size.controlHeight, height: Size.controlHeight)
            .help("Contexto: \(text)")
            .accessibilityElement()
            .accessibilityLabel("Janela de contexto")
            .accessibilityValue(text)
        }
    }
}

/// Detalhes do que o runtime de fato usa nesta sessão.
struct SessionDetailsView: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID

    var body: some View {
        // Só existe com o popover aberto: aqui a sessão completa é necessária, por causa do uso.
        if let session = model.sessions.session(sessionID) { SessionDetailsContent(session: session) }
    }
}

private struct SessionDetailsContent: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text("Detalhes da sessão").type(Typo.sectionTitle).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            Grid(alignment: .leading, horizontalSpacing: Size.space4, verticalSpacing: Size.space2) {
                row("Agente", model.agentShortName(session.selection.providerID))
                row("Modelo", modelText)
                row("Raciocínio", session.runtimeInfo?.effort.map(EffortLabel.text) ?? session.selection.effort.map(EffortLabel.text) ?? "Padrão do modelo")
                row("Velocidade", session.runtimeInfo?.speed ?? session.selection.speed ?? "Padrão")
                row("Permissões", session.runtimeInfo?.permissionDescription ?? "Padrão do agente")
                row("Pasta", session.runtimeInfo?.workingDirectory ?? session.workingDirectory ?? "Nenhuma pasta escolhida")
                if let version = session.runtimeInfo?.cliVersion { row("Versão da CLI", version) }
                if let context = session.contextUsage.flatMap(TokenFormat.context) { row("Contexto", context) }
                let total = session.totalUsage
                if total.totalTokens > 0 {
                    row("Tokens na sessão", TokenFormat.short(total.totalTokens) + (total.costUSD.map { " · \(TokenFormat.cost($0)) estimados" } ?? ""))
                }
            }
            if session.runtimeInfo == nil {
                Text("Os valores efetivos aparecem depois do primeiro turno; até lá, mostra o que foi pedido.")
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Button("Ver uso de todas as sessões") { model.connectors.navigate(to: .usage) }
                .buttonStyle(WSButtonStyle(variant: .link))
        }
        .padding(Size.space4)
        .frame(width: 380, alignment: .leading)
    }

    private var modelText: String {
        let requested = model.sessions.model(for: session.selection)?.displayName ?? session.selection.modelID
        guard let effective = session.runtimeInfo?.model, effective != session.selection.modelID else { return requested }
        return "\(effective) (pedido: \(requested))"
    }

    private func row(_ label: String, _ value: String) -> some View {
        GridRow {
            Text(label).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            Text(value).type(Typo.body).foregroundStyle(Palette.text).textSelection(.enabled).lineLimit(3)
        }
        .accessibilityElement(children: .combine)
    }
}
