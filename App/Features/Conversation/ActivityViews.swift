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
    var label: UIText {
        switch self {
        case .command: UIText(.activityKindCommand)
        case .fileChange: UIText(.activityKindFileChange)
        case .search: UIText(.activityKindSearch)
        case .toolCall: UIText(.activityKindTool)
        case .mcpToolCall: UIText(.activityKindMcpTool)
        case .webSearch: UIText(.activityKindWebSearch)
        case .imageGeneration: UIText(.activityKindImage)
        case .reasoning: UIText(.activityKindReasoning)
        case .plan: UIText(.activityKindPlan)
        }
    }
}

extension ActivityItem.State {
    var label: UIText {
        switch self {
        case .running: UIText(.activityStateRunning)
        case .completed: UIText(.activityStateCompleted)
        case .failed: UIText(.activityStateFailed)
        case .declined: UIText(.activityStateDeclined)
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
    static func text(_ seconds: TimeInterval) -> UIText {
        if seconds < 1 { return UIText(.activityMilliseconds(value: "\(Int((seconds * 1000).rounded()))")) }
        if seconds < 60 {
            return UIText { .activitySeconds(value: seconds.formatted(.number.precision(.fractionLength(1)).locale($0.locale))) }
        }
        return UIText(.activityMinutesSeconds(minutes: "\(Int(seconds) / 60)", seconds: "\(Int(seconds) % 60)"))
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
            CollapsibleActivityGroup(header: ActivityGroupPresentation.header(for: actions), title: current.shownTitle,
                                     isCode: current.kind == .command,
                                     label: UIText { [summary = TimelineBlocks.summary(actions)] text in .activityAgentActions(summary: text(summary)) },
                                     value: current.shownTitle) {
                ActivityRows(items: actions, subagentName: subagentName, timeline: timeline)
            }
        }
    }

    private func subagentGroup(_ entries: [ActivityGroups.SubagentActions]) -> some View {
        let title = SubagentGroupPresentation.title(subagents) as UIText
        return CollapsibleActivityGroup(header: SubagentGroupPresentation.header(subagents), title: title,
                                        label: UIText { [title = title] text in .activitySubagents(title: text(title)) }) {
            CascadeRows(items: entries, isSeparated: true) { entry in
                SubagentActivityRow(subagent: entry.subagent, items: entry.items, timeline: timeline)
            }
        }
    }

    private func files(_ groups: ActivityGroups) -> some View {
        let count = TurnFilesPresentation.count(groups.fileCount)
        return CollapsibleActivityGroup(header: ActivityGroupPresentation.header(for: groups.fileChanges),
                                        title: UIText(.activityFilesChanged(count: groups.fileCount)),
                                        label: UIText { [count = count] text in .activityChangedFiles(count: text(count)) }) {
            CascadeRows(items: groups.files) { file in
                TurnFileRow(file: file, onCopy: copyFile.map { copy in { copy(file) } })
            }
            ActivityRows(items: groups.fileChanges, subagentName: subagentName, timeline: timeline, precedingRows: groups.files.count)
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
                                         title: UIText { [count = count] text in .activityTurnChanges(count: text(count)) },
                                         label: UIText { [count = count] text in .activityChangedFiles(count: text(count)) }, value: UIText(.activityTurnTotal)) {
                    CascadeRows(items: files) { file in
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
    let title: UIText
    var isCode = false
    let label: UIText
    var value: UIText?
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
                            ActivitySpinner().tint(Palette.accent)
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
            .accessibilityValue(UIText.joined([isExpanded ? UIText(.activityExpanded) : UIText(.activityCollapsed), value], separator: ", "))
            .accessibilityHint(isExpanded ? UIText(.activityCollapse) : UIText(.activityExpand))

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
                    Text(subagent.info.titleText).type(Typo.activity).modifier(CenteredLine(style: Typo.activity))
                        .foregroundStyle(Palette.text).lineLimit(1).layoutPriority(1)
                    if let current {
                        Text(current.shownTitle).type(Typo.caption, monospaced: current.kind == .command)
                            .foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
                    }
                    Spacer(minLength: Size.space2)
                    if !items.isEmpty || subagent.duration != nil {
                        Text(detail).type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit()
                            .fixedSize().layoutPriority(2)
                    }
                    if status.isActive { ActivitySpinner().accessibilityHidden(true) } else {
                        StatusGlyph(symbol: status.symbol, tone: status.tone.calm)
                    }
                }
                .contentShape(Rectangle())
                .frame(minHeight: 24)
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing(radius: 4)
            .help(subagent.info.titleText)
            .accessibilityLabel(UIText { [title = subagent.info.titleText] text in .activitySubagentNamed(title: text(title)) })
            .accessibilityValue(UIText.joined([status.label, detail, current?.shownTitle], separator: ", "))
            .accessibilityHint(items.isEmpty ? .verbatim("") : expanded ? UIText(.activityCollapseActions) : UIText(.activityShowActions))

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
    var precedingRows = 0

    var body: some View {
        CascadeRows(items: items, isSeparated: true, precedingRows: precedingRows) { item in
            LiveActivityRow(item: item, node: timeline?.activity(item.id), subagentName: subagentName(item.subagentID))
        }
    }
}

/// Linhas de um grupo aberto: surgem uma a uma ao abrir. A que chega com o grupo já aberto surge sem esperar as outras.
private struct CascadeRows<Item: Identifiable, Row: View>: View {
    let items: [Item]
    var isSeparated = false
    /// Linhas acima destas no mesmo grupo, para a cascata seguir de uma lista para a outra.
    var precedingRows = 0
    @ViewBuilder let row: (Item) -> Row
    @State private var batch = EntranceBatch()

    var body: some View {
        let start = batch.start(count: items.count)
        let animates = batch.animates == true
        // Só na abertura as linhas de cima ainda estão surgindo.
        let offset = start == 0 ? precedingRows : -start
        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
            if animates { row(item).entrance(order: index + offset) } else { row(item) }
            if isSeparated, index < items.count - 1 {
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
                    Text(item.shownTitle)
                        .type(item.kind == .command ? Typo.codeBlock : Typo.activity, monospaced: item.kind == .command)
                        .modifier(CenteredLine(style: item.kind == .command ? Typo.codeBlock : Typo.activity))
                        .foregroundStyle(Palette.text).lineLimit(expanded ? 4 : 1).truncationMode(.middle)
                    Spacer(minLength: Size.space2)
                    if let duration = item.duration {
                        Text(DurationFormat.text(duration)).type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit()
                    }
                    if item.state == .running { ActivitySpinner().accessibilityHidden(true) } else {
                        StatusGlyph(symbol: item.state.symbol, tone: presentation.statusTone.calm)
                    }
                }
                .contentShape(Rectangle())
                .frame(minHeight: 24)
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing(radius: 4)
            .help(item.shownTitle)
            .accessibilityLabel(spokenTitle)
            .accessibilityValue(accessibilityValue)
            .accessibilityHint(hasDetail ? (expanded ? UIText(.activityCollapseDetails) : UIText(.activityShowDetails)) : .verbatim(""))

            if expanded {
                VStack(alignment: .leading, spacing: Size.space2) {
                    if item.kind == .command { detail(title: UIText(.activityKindCommand), text: item.title) }
                    if let input = visibleInput {
                        detail(title: item.kind == .command ? UIText(.activityFolder) : UIText(.activityInput), text: input)
                    }
                    if !item.output.isEmpty {
                        outputDetail(title: item.kind == .fileChange ? UIText(.activityChanges) : UIText(.activityOutput),
                                     text: item.kind == .imageGeneration ? model.text(KnownName.output(item.output)) : item.output)
                        if item.outputTruncated {
                            Text(UIText(.activityOutputTruncated)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    // A imagem gerada já aparece na conversa, fora das ações.
                    if item.kind != .imageGeneration, let data = item.previewImage {
                        if let size = ThumbnailStore.shared.size(of: data) {
                            PreviewImage(source: .data(data), size: size, box: CGSize(width: 360, height: 240))
                                .accessibilityLabel(UIText(.activityToolImage))
                                .imageActions(openLabel: UIText(.activityOpenToolImage), open: {
                                    model.imagePreview = ImagePreview(title: item.shownTitle, source: .local(.data(data)))
                                }, copyLabel: UIText(.activityCopyToolImage), copy: {
                                    model.showToast(model.conversationActions.copyImage(.image(data)))
                                })
                        } else {
                            Text(UIText(.activityImagePreviewUnavailable)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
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

    private var spokenTitle: UIText {
        let title = UIText.joined([item.kind.label, item.shownTitle], separator: ": ")
        guard let subagentName else { return title }
        return .joined([UIText(.activitySubagentPrefix(name: subagentName)), title], separator: ", ")
    }

    private var accessibilityValue: UIText {
        .joined([item.state.label, item.exitCode.map { UIText(.activityExitCodeInline(code: "\($0)")) }, item.duration.map(DurationFormat.text)],
                separator: ", ")
    }

    private func detail(title: UIText, text: String) -> some View {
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
    private func outputDetail(title: UIText, text: String) -> some View {
        detail(title: title, text: text) {
            OutputTextView(text: text,
                           style: OutputTextStyle(size: fonts.pointSize(base: Typo.codeBlock.size),
                                                  lineHeight: Typo.codeBlock.lineHeight(for: fonts)),
                           label: title, maxHeight: 220)
        }
    }

    private func detail(title: UIText, text: String, @ViewBuilder content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: Size.space2) {
                Text(title).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                Spacer(minLength: 0)
                IconButton(symbol: "document.on.document", label: UIText { [title] text in .activityCopyPart(part: text(title).lowercased(with: text.locale)) }, size: 24) {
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
    @Environment(\.entranceMemory) private var entrances
    @Environment(\.windowPresentation) private var window
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let _ = BodyCounter.hit("PlanCard")
        let isExpanded = expanded ?? !plan.isComplete
        VStack(alignment: .leading, spacing: Size.space2) {
            Button { expanded = !isExpanded } label: {
                HStack(spacing: Size.space2) {
                    Image(systemName: plan.isComplete ? "checkmark.circle.fill" : "checklist")
                        .foregroundStyle(plan.isComplete ? Tone.good.foreground : Palette.textSecondary)
                    Text(UIText(.activityAgentPlan)).type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                    Text(UIText(.activityPlanProgress(completedCount: "\(plan.completedCount)", stepsCount: "\(plan.steps.count)"))).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    Spacer(minLength: 0)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down").font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(Palette.textSecondary)
                }
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel(UIText(.activityPlanProgressSpoken(completedCount: "\(plan.completedCount)", stepsCount: "\(plan.steps.count)")))
            .accessibilityValue(isExpanded ? UIText(.activityOpenState) : UIText(.activityClosedState))
            if isExpanded {
                if let explanation = plan.explanation, !explanation.isEmpty {
                    Text(explanation).type(Typo.body).foregroundStyle(Palette.text)
                }
                let start = entrances?.batch(of: PlanEntrance.cardKey(plan)).start(count: plan.steps.count) ?? 0
                // A identidade inclui o turno: as etapas de outro plano são outras linhas.
                ForEach(Array(plan.steps.enumerated()), id: \.offset) { index, step in
                    let key = PlanEntrance.stepKey(plan, index)
                    row(step).entrance(key: key, order: index - start).id(key)
                }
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
                    ActivitySpinner()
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
        // O símbolo, a cor e o risco trocam sem salto quando a etapa muda de estado.
        .animation(reduceMotion || window?.moves == false ? nil : .easeOut(duration: Tokens.Motion.transition), value: step.status)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(UIText.joined([.verbatim(step.text), step.label], separator: ", "))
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
    var label: UIText {
        switch status {
        case .pending: UIText(.activityStepPending)
        case .inProgress: UIText(.activityStepInProgress)
        case .completed: UIText(.activityStepCompleted)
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
            .help(UIText { [usage = text] text in .activityContextUsage(text: text(usage)) })
            .accessibilityElement()
            .accessibilityLabel(UIText(.activityContextWindow))
            .accessibilityValue(UIText(text))
        }
    }
}
