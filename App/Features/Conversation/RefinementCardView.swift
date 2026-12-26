import Application
import Domain
import SwiftUI

/// Textos do refinamento para a tela e para o leitor de tela.
enum RefinementText {
    static func title(_ phase: RequirementRefinement.Phase, replyIsQuestion: Bool) -> String {
        switch phase {
        case .loading: "Lendo o card"
        case .refining: "Refinando requisitos"
        case .awaitingReply: replyIsQuestion ? "Aguardando sua resposta" : "O turno terminou sem a especificação"
        case .reviewing: "Especificação para revisar"
        case .implementing: "Implementando a especificação"
        case .finished: "Refinamento concluído"
        case .failed: "O refinamento falhou"
        case .interrupted: "Refinamento interrompido"
        case .cancelled: "Refinamento cancelado"
        }
    }

    static func symbol(_ phase: RequirementRefinement.Phase) -> String {
        switch phase {
        case .loading: "arrow.down.doc"
        case .refining: "text.magnifyingglass"
        case .awaitingReply: "questionmark.bubble"
        case .reviewing, .implementing, .finished: "checklist"
        case .failed: "exclamationmark.triangle.fill"
        case .interrupted, .cancelled: "pause.circle"
        }
    }

    static func describe(_ error: NormalizedError) -> String { [error.message, error.recovery].compactMap { $0 }.joined(separator: " ") }
}

/// Refinamento em curso, no fim da conversa. Substitui o cartão do plano nessa sessão.
struct RefinementCardView: View {
    @Environment(AppModel.self) private var model
    let projection: SessionProjection

    private var id: SessionID { projection.id }

    var body: some View {
        let _ = BodyCounter.hit("RefinementCardView")
        if let refinement = projection.refinement {
            VStack(alignment: .leading, spacing: Size.space3) {
                header(refinement)
                content(refinement)
            }
            .padding(Size.space4)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Size.radiusCard).fill(Palette.surface))
            .overlay(RoundedRectangle(cornerRadius: Size.radiusCard).strokeBorder(Palette.separator))
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("refinement-card")
        }
    }

    private func header(_ refinement: RequirementRefinement) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Label(RefinementText.title(refinement.phase, replyIsQuestion: refinement.replyIsQuestion), systemImage: RefinementText.symbol(refinement.phase))
                .type(Typo.bodyEmphasis)
                .foregroundStyle(refinement.phase == .failed ? Palette.error : Palette.input)
                .accessibilityAddTraits(.isHeader)
            RefinementCardLink(card: refinement.card)
        }
    }

    @ViewBuilder private func content(_ refinement: RequirementRefinement) -> some View {
        switch refinement.phase {
        case .loading:
            if refinement.limits.commentsUnavailable {
                text("O card foi lido, mas os comentários não. Sem eles, a especificação registra essa limitação.")
                actions {
                    primary("Continuar sem os comentários") { model.sessions.continueWithoutComments(id) }
                    secondary("Tentar novamente") { model.sessions.resumeRefinement(id) }
                    cancelButton("Cancelar")
                }
            } else {
                HStack(spacing: Size.space2) {
                    ProgressView().controlSize(.small)
                    text("O seu texto continua no compositor até o agente aceitar.")
                }
                actions { cancelButton("Cancelar") }
            }
        case .refining:
            text("O agente analisa o projeto sem alterá-lo. Comandos que você aprovar ainda podem mudar arquivos.")
            actions { cancelButton("Cancelar refinamento") }
        case .awaitingReply:
            text(refinement.replyIsQuestion ? "Responda no compositor para continuar o refinamento."
                 : "Escreva no compositor para continuar ou peça a especificação.")
            actions {
                if !refinement.replyIsQuestion {
                    primary("Pedir a especificação") { model.sessions.requestSpecification(id) }
                        .disabled(projection.isRunning)
                }
                secondary("Ver refinamento") { model.showRefinement(id) }
                cancelButton("Cancelar refinamento")
            }
        case .reviewing:
            if let revision = refinement.latestRevision { RefinementReview(projection: projection, refinement: refinement, revision: revision) }
        case .failed, .interrupted:
            if let error = refinement.error { text(RefinementText.describe(error)) }
            actions {
                primary(refinement.phase == .failed ? "Tentar novamente" : "Retomar") { model.sessions.resumeRefinement(id) }
                    .disabled(projection.isRunning)
                cancelButton(refinement.hasStarted ? "Cancelar refinamento" : "Cancelar")
            }
        case .implementing, .finished, .cancelled: EmptyView()
        }
    }

    private func text(_ text: String) -> some View {
        Text(text).type(Typo.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
    }

    private func actions(@ViewBuilder _ buttons: () -> some View) -> some View {
        FlowLayout(spacing: Size.space2) { buttons() }
    }

    private func primary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(WSButtonStyle(variant: .primary))
    }

    private func secondary(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(WSButtonStyle(variant: .secondary))
    }

    /// Antes do primeiro turno não há o que perder; depois, a tela confirma.
    private func cancelButton(_ title: String) -> some View {
        secondary(title) {
            if projection.refinement?.hasStarted == true { model.refinementToCancel = id } else { model.sessions.cancelRefinement(id) }
        }
    }
}

/// Origem, título e número do card, com o link.
struct RefinementCardLink: View {
    @Environment(\.openURL) private var openURL
    let card: RefinementCardReference

    private var isWeb: Bool { card.link?.scheme == "https" }

    var body: some View {
        HStack(spacing: Size.space2) {
            Text("\(card.originName) · \(card.label) \(card.title)").type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(2)
            if isWeb, let link = card.link {
                Button("Abrir card", systemImage: "arrow.up.right.square") { openURL(link) }
                    .buttonStyle(WSButtonStyle(variant: .link))
                    .help("Abrir no \(card.originName)")
            }
        }
    }
}

/// Revisão à espera da decisão: validação, avisos, conferência do card e ações.
private struct RefinementReview: View {
    @Environment(AppModel.self) private var model
    let projection: SessionProjection
    let refinement: RequirementRefinement
    let revision: RequirementRefinement.Revision

    private var id: SessionID { projection.id }

    var body: some View {
        let session = projection.info
        let modes = model.sessions.supportedPermissionModes(session.selection.providerID)
        let permission = modes.contains(session.permissionMode) ? session.permissionMode : .supervised
        let check = model.sessions.refinementChecks[id]
        VStack(alignment: .leading, spacing: Size.space3) {
            Label(revision.isValid ? "Revisão \(revision.number) · completa e sem pendências" : "Revisão \(revision.number) · incompleta",
                  systemImage: revision.isValid ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .type(Typo.body).foregroundStyle(revision.isValid ? Palette.success : Palette.warning)
            if !revision.isValid { notes(revision.issues.map(\.message)) }
            RefinementChanges(changes: refinement.changes)
            if let issue = model.sessions.refinementAccountIssue(id) {
                Text(issue).type(Typo.body).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let check { RefinementCheckView(sessionID: id, check: check, snapshot: refinement.snapshot) }
            Text("Implementar usa \(model.agentShortName(session.selection.providerID)) · \(session.selection.modelID), em \(((session.workingDirectory ?? "") as NSString).lastPathComponent), com a permissão \(permission.label).")
                .type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: Size.space2) {
                if revision.isValid {
                    Button(check == .reading ? "Conferindo o card…" : "Aprovar e implementar") { model.sessions.approveRefinement(id) }
                        .buttonStyle(WSButtonStyle(variant: .primary))
                        .disabled(!model.sessions.canApproveRefinement(id))
                        .help("Relê o card e, se nada mudou, sai do planejamento e implementa")
                } else {
                    Button("Pedir correção") { model.sessions.requestSpecification(id) }
                        .buttonStyle(WSButtonStyle(variant: .primary)).disabled(projection.isRunning)
                }
                button("Continuar refinando") { model.continueRefining(id) }
                    .help("Escreva no compositor o que mudar na especificação")
                if model.canPublishRefinement(id) {
                    button("Atualizar card original") { Task { await model.openRefinementPublishing(id) } }
                        .help("Mostra a prévia do que será gravado na descrição do card")
                }
                button("Ver refinamento") { model.showRefinement(id) }
                button("Copiar especificação") { model.copySpecification(revision, in: id) }
                button("Cancelar refinamento") { model.refinementToCancel = id }
            }
        }
    }

    private func button(_ title: String, _ action: @escaping () -> Void) -> some View {
        Button(title, action: action).buttonStyle(WSButtonStyle(variant: .secondary))
    }

    private func notes(_ notes: [String]) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            ForEach(Array(notes.enumerated()), id: \.offset) { Text("• \($1)").type(Typo.body).foregroundStyle(Palette.text) }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Arquivos do projeto que mudaram durante o refinamento.
struct RefinementChanges: View {
    let changes: RequirementRefinement.ProjectChanges?
    private static let limit = 8

    var body: some View {
        switch changes {
        case .files(let files) where !files.isEmpty:
            VStack(alignment: .leading, spacing: Size.space1) {
                Label("O projeto mudou durante o refinamento, talvez por você. Nada foi revertido.", systemImage: "exclamationmark.triangle")
                    .type(Typo.body).foregroundStyle(Palette.warning)
                Text(files.prefix(Self.limit).joined(separator: "\n") + (files.count > Self.limit ? "\ne mais \(files.count - Self.limit)" : ""))
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .unknown:
            Text("Sem um repositório Git, não dá para conferir se algum arquivo mudou durante o refinamento.")
                .type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
        case .files, nil: EmptyView()
        }
    }
}

/// Resultado da releitura do card antes de implementar.
private struct RefinementCheckView: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID
    let check: RefinementCheck
    let snapshot: RefinementCardSnapshot?

    var body: some View {
        switch check {
        case .reading: EmptyView()
        case .changed(let card, let fields):
            VStack(alignment: .leading, spacing: Size.space2) {
                message("O card mudou desde a leitura: \(fields.map { $0.label.lowercased() }.joined(separator: ", ")).")
                if let snapshot {
                    let current = RefinementCardSnapshot(card)
                    ForEach(fields, id: \.self) { field in
                        TextDiffView(title: field.label, old: snapshot.value(of: field), new: current.value(of: field))
                    }
                }
                reload
            }
        case .newComments:
            VStack(alignment: .leading, spacing: Size.space2) {
                message("Há comentários novos no card.")
                HStack(spacing: Size.space2) {
                    reload
                    Button("Implementar assim mesmo") { model.sessions.approveIgnoringComments(sessionID) }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                }
            }
        case .failed(let error):
            VStack(alignment: .leading, spacing: Size.space2) {
                message("Não foi possível conferir o card. \(RefinementText.describe(error))")
                Button("Tentar novamente") { model.sessions.approveRefinement(sessionID) }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
            }
        }
    }

    private var reload: some View {
        Button("Recarregar e revisar") { _ = model.sessions.reloadRefinement(sessionID) }.buttonStyle(WSButtonStyle(variant: .secondary))
    }

    private func message(_ text: String) -> some View {
        Text(text).type(Typo.body).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
    }
}

/// Diferença entre dois textos. O cálculo fica fora do `body` e da thread principal.
struct TextDiffView: View {
    private struct Pair: Equatable { let old: String; let new: String }

    let title: String
    let old: String
    let new: String
    @State private var lines: [TextDiff.Line] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            Text(title).type(Typo.caption).foregroundStyle(Palette.textSecondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    ForEach(Array(lines.enumerated()), id: \.offset) { _, line in row(line) }
                }
            }
            .frame(maxHeight: 220)
            .fixedSize(horizontal: false, vertical: lines.count < 10)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.neutralSurface))
        }
        .task(id: Pair(old: old, new: new)) {
            let result = await Self.compare(old, new)
            if !Task.isCancelled { lines = result }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Diferença em \(title)")
    }

    @concurrent private nonisolated static func compare(_ old: String, _ new: String) async -> [TextDiff.Line] {
        TextDiff.lines(from: old, to: new, context: 2)
    }

    private func row(_ line: TextDiff.Line) -> some View {
        let (sign, background, spoken): (String, Color, String) = switch line.kind {
        case .added: ("+ ", Palette.success.opacity(0.12), "Entrou: ")
        case .removed: ("− ", Palette.error.opacity(0.12), "Saiu: ")
        case .same: ("  ", .clear, "")
        case .hidden: ("⋯ ", .clear, "")
        }
        return Text(sign + line.text)
            .type(Typo.codeBlock, monospaced: true)
            .foregroundStyle(line.kind == .hidden || line.kind == .same ? Palette.textSecondary : Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Size.space2)
            .background(background)
            .accessibilityLabel(spoken + line.text)
    }
}
