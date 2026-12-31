import Application
import Domain
import SwiftUI

/// Textos do refinamento para a tela e para o leitor de tela.
enum RefinementText {
    static func title(_ phase: RequirementRefinement.Phase, replyIsQuestion: Bool) -> UIText {
        switch phase {
        case .loading: UIText(.refinementLoading)
        case .refining: UIText(.refinementRefining)
        case .awaitingReply: replyIsQuestion ? UIText(.refinementAwaitingReply) : UIText(.refinementNoSpecification)
        case .reviewing: UIText(.refinementReviewing)
        case .implementing: UIText(.refinementImplementing)
        case .finished: UIText(.refinementFinished)
        case .failed: UIText(.refinementFailed)
        case .interrupted: UIText(.refinementInterrupted)
        case .cancelled: UIText(.refinementCancelled)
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

    static func describe(_ error: NormalizedError) -> UIText { UIText(error.shownText) }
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
                text(UIText(.refinementCommentsUnavailable))
                actions {
                    primary(UIText(.refinementContinueWithoutComments)) { model.sessions.continueWithoutComments(id) }
                    secondary(UIText(.conversationTryAgain)) { model.sessions.resumeRefinement(id) }
                    cancelButton(UIText(.commonCancel))
                }
            } else {
                HStack(spacing: Size.space2) {
                    ProgressView().controlSize(.small)
                    text(UIText(.refinementDraftKept))
                }
                actions { cancelButton(UIText(.commonCancel)) }
            }
        case .refining:
            text(UIText(.refinementRefiningExplanation))
            actions { cancelButton(UIText(.refinementCancel)) }
        case .awaitingReply:
            text(refinement.replyIsQuestion ? UIText(.refinementReplyInComposer)
                 : UIText(.refinementWriteOrRequest))
            actions {
                if !refinement.replyIsQuestion {
                    primary(UIText(.refinementRequestSpecification)) { model.sessions.requestSpecification(id) }
                        .disabled(projection.isRunning)
                }
                secondary(UIText(.refinementView)) { model.showRefinement(id) }
                cancelButton(UIText(.refinementCancel))
            }
        case .reviewing:
            if let revision = refinement.latestRevision { RefinementReview(projection: projection, refinement: refinement, revision: revision) }
        case .failed, .interrupted:
            if let error = refinement.error { text(RefinementText.describe(error)) }
            actions {
                primary(refinement.phase == .failed ? UIText(.conversationTryAgain) : UIText(.refinementResume)) { model.sessions.resumeRefinement(id) }
                    .disabled(projection.isRunning)
                cancelButton(refinement.hasStarted ? UIText(.refinementCancel) : UIText(.commonCancel))
            }
        case .implementing, .finished, .cancelled: EmptyView()
        }
    }

    private func text(_ text: UIText) -> some View {
        Text(text).type(Typo.body).foregroundStyle(Palette.text).fixedSize(horizontal: false, vertical: true)
    }

    private func actions(@ViewBuilder _ buttons: () -> some View) -> some View {
        FlowLayout(spacing: Size.space2) { buttons() }
    }

    private func primary(_ title: UIText, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(title, action: action).buttonStyle(WSButtonStyle(variant: .primary))
    }

    private func secondary(_ title: UIText, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(title, action: action).buttonStyle(WSButtonStyle(variant: .secondary))
    }

    /// Antes do primeiro turno não há o que perder; depois, a tela confirma.
    private func cancelButton(_ title: UIText) -> some View {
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
                Button(UIText(.refinementOpenCard), systemImage: "arrow.up.right.square") { openURL(link) }
                    .buttonStyle(WSButtonStyle(variant: .link))
                    .help(UIText(.refinementOpenIn(originName: card.originName)))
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
        let modes = model.sessions.supportedPermissionModes(session.selection.account)
        let permission = modes.contains(session.permissionMode) ? session.permissionMode : .supervised
        let check = model.sessions.refinementChecks[id]
        VStack(alignment: .leading, spacing: Size.space3) {
            Label(revision.isValid ? UIText(.refinementRevisionComplete(number: "\(revision.number)")) : UIText(.refinementRevisionIncomplete(number: "\(revision.number)")),
                  systemImage: revision.isValid ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                .type(Typo.body).foregroundStyle(revision.isValid ? Palette.success : Palette.warning)
            if !revision.isValid { notes(revision.issues.map(\.message)) }
            RefinementChanges(changes: refinement.changes)
            if let issue = model.sessions.refinementAccountIssue(id) {
                Text(issue).type(Typo.body).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
            }
            if let check { RefinementCheckView(sessionID: id, check: check, snapshot: refinement.snapshot) }
            Text(UIText { [agentLabel = model.agentLabel(session.selection.account), modelID = session.selection.modelID, lastPathComponent = ((session.workingDirectory ?? "") as NSString).lastPathComponent, label = permission.label] text in .refinementImplementWith(agentLabel: text(agentLabel), modelID: modelID, lastPathComponent: lastPathComponent, label: text(label)) })
                .type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            FlowLayout(spacing: Size.space2) {
                if revision.isValid {
                    Button(check == .reading ? UIText(.refinementCheckingCard) : UIText(.refinementApproveAndImplement)) { model.sessions.approveRefinement(id) }
                        .buttonStyle(WSButtonStyle(variant: .primary))
                        .disabled(!model.sessions.canApproveRefinement(id))
                        .help(UIText(.refinementApproveHint))
                } else {
                    Button(UIText(.refinementRequestFix)) { model.sessions.requestSpecification(id) }
                        .buttonStyle(WSButtonStyle(variant: .primary)).disabled(projection.isRunning)
                }
                button(UIText(.refinementKeepRefining)) { model.continueRefining(id) }
                    .help(UIText(.refinementKeepRefiningHint))
                if model.canPublishRefinement(id) {
                    button(UIText(.refinementUpdateCard)) { Task { await model.openRefinementPublishing(id) } }
                        .help(UIText(.refinementUpdateCardHint))
                }
                button(UIText(.refinementView)) { model.showRefinement(id) }
                button(UIText(.refinementCopySpecification)) { model.copySpecification(revision, in: id) }
                button(UIText(.refinementCancel)) { model.refinementToCancel = id }
            }
        }
    }

    private func button(_ title: UIText, _ action: @escaping @MainActor () -> Void) -> some View {
        Button(title, action: action).buttonStyle(WSButtonStyle(variant: .secondary))
    }

    private func notes(_ notes: [AppText]) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            ForEach(Array(notes.enumerated()), id: \.offset) { Text(UIText.joined([.verbatim("•"), UIText($1)], separator: " ")).type(Typo.body).foregroundStyle(Palette.text) }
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
                Label(UIText(.refinementProjectChanged), systemImage: "exclamationmark.triangle")
                    .type(Typo.body).foregroundStyle(Palette.warning)
                Text(UIText.joined(files.prefix(Self.limit).map(UIText.verbatim)
                    + [files.count > Self.limit ? UIText(.refinementMoreFiles(count: "\(files.count - Self.limit)")) : nil], separator: "\n"))
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary).textSelection(.enabled)
            }
            .fixedSize(horizontal: false, vertical: true)
        case .unknown:
            Text(UIText(.refinementNoRepository))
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
                message(UIText { [fields] text in
                    .refinementCardChanged(fields: fields.map { text($0.label).lowercased(with: text.locale) }.joined(separator: ", "))
                })
                if let snapshot {
                    let current = RefinementCardSnapshot(card)
                    ForEach(fields, id: \.self) { field in
                        TextDiffView(title: UIText(field.label), old: snapshot.value(of: field), new: current.value(of: field))
                    }
                }
                reload
            }
        case .newComments:
            VStack(alignment: .leading, spacing: Size.space2) {
                message(UIText(.refinementNewComments))
                HStack(spacing: Size.space2) {
                    reload
                    Button(UIText(.refinementImplementAnyway)) { model.sessions.approveIgnoringComments(sessionID) }
                        .buttonStyle(WSButtonStyle(variant: .secondary))
                }
            }
        case .failed(let error):
            VStack(alignment: .leading, spacing: Size.space2) {
                message(UIText { [describe = RefinementText.describe(error)] text in .refinementCheckFailed(describe: text(describe)) })
                Button(UIText(.conversationTryAgain)) { model.sessions.approveRefinement(sessionID) }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
            }
        }
    }

    private var reload: some View {
        Button(UIText(.refinementReloadAndReview)) { _ = model.sessions.reloadRefinement(sessionID) }.buttonStyle(WSButtonStyle(variant: .secondary))
    }

    private func message(_ text: UIText) -> some View {
        Text(text).type(Typo.body).foregroundStyle(Palette.warning).fixedSize(horizontal: false, vertical: true)
    }
}

/// Diferença entre dois textos. O cálculo fica fora do `body` e da thread principal.
struct TextDiffView: View {
    private struct Pair: Equatable { let old: String; let new: String }

    let title: UIText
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
        .accessibilityLabel(UIText { [title = title] text in .refinementDifferenceIn(title: text(title)) })
    }

    @concurrent private nonisolated static func compare(_ old: String, _ new: String) async -> [TextDiff.Line] {
        TextDiff.lines(from: old, to: new, context: 2)
    }

    private func row(_ line: TextDiff.Line) -> some View {
        let (sign, background): (String, Color) = switch line.kind {
        case .added: ("+ ", Palette.success.opacity(0.12))
        case .removed: ("− ", Palette.error.opacity(0.12))
        case .same: ("  ", .clear)
        case .hidden: ("⋯ ", .clear)
        }
        return Text(UIText.joined([.verbatim(sign), shown(line)], separator: ""))
            .type(Typo.codeBlock, monospaced: true)
            .foregroundStyle(line.kind == .hidden || line.kind == .same ? Palette.textSecondary : Palette.text)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, Size.space2)
            .background(background)
            .accessibilityLabel(spoken(line))
    }

    private func shown(_ line: TextDiff.Line) -> UIText {
        line.hiddenCount.map { UIText(.refinementSameLines(count: $0)) } ?? .verbatim(line.text)
    }

    private func spoken(_ line: TextDiff.Line) -> UIText {
        switch line.kind {
        case .added: UIText(.refinementLineAdded(line: line.text))
        case .removed: UIText(.refinementLineRemoved(line: line.text))
        case .same, .hidden: shown(line)
        }
    }
}
