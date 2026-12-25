import SwiftUI
import Domain

/// Revisão do merge de uma branch em outra: o que vai, para onde e o que impede.
struct GitMergeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var source: String
    @State private var destination = ""
    @State private var branches: [String] = []
    @State private var review: GitMergeReview?
    @State private var failure: String?
    @State private var isMerging = false
    @State private var pushes = false
    @State private var cleans = false
    /// Cresce para ler tudo de novo com as mesmas branches.
    @State private var attempt = 0

    private struct Request: Equatable { let source: String, destination: String, attempt: Int }

    private static let shownCommits = 5

    init(root: String, source: String) {
        self.root = root
        _source = State(initialValue: source)
    }

    private var git: GitController { model.git }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                SectionTitle(text: "Fazer merge")
                Spacer()
                IconButton(symbol: "xmark", label: "Fechar", size: Size.scmRowHeight, iconSize: 14) { dismiss() }.disabled(isMerging)
            }
            .padding(Size.space4)
            Divider().overlay(Palette.separator)
            VStack(alignment: .leading, spacing: Size.space3) {
                route
                if let failure { InlineNotice(tone: .error, title: failure) }
                if let review { details(review) }
                else if failure == nil {
                    ProgressView().controlSize(.small).frame(maxWidth: .infinity, minHeight: 80).accessibilityLabel("Comparando as branches")
                }
            }
            .padding(Size.space4)
            Divider().overlay(Palette.separator)
            footer
        }
        .frame(width: 540)
        .background(Palette.surface)
        .interactiveDismissDisabled(isMerging)
        .onChange(of: [source, destination]) { failure = nil }
        .task(id: Request(source: source, destination: destination, attempt: attempt)) { await load() }
    }

    // MARK: Origem e destino

    private var route: some View {
        HStack(spacing: Size.space2) {
            branchField("De", selection: $source, detail: review.map { $0.plan.sourceFolder.map(folderName) ?? "sem pasta aberta" })
            Image(systemName: "arrow.right").foregroundStyle(Palette.accent).accessibilityHidden(true)
            branchField("Para", selection: $destination, detail: review.map { folderName($0.plan.folder) })
        }
        .disabled(isMerging)
    }

    private func branchField(_ label: String, selection: Binding<String>, detail: String?) -> some View {
        Menu {
            ForEach(branches, id: \.self) { branch in
                Button { selection.wrappedValue = branch } label: {
                    if branch == selection.wrappedValue { Label(branch, systemImage: "checkmark") } else { Text(branch) }
                }
            }
        } label: {
            HStack(spacing: Size.space2) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(label).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    Label(selection.wrappedValue.isEmpty ? "Escolher branch" : selection.wrappedValue, systemImage: "arrow.triangle.branch")
                        .type(Typo.label).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                    Text(detail ?? " ").type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
                }
                Spacer(minLength: 0)
                Image(systemName: "chevron.down").font(.system(size: 10, weight: .semibold)).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, Size.space2)
            .gitField()
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .menuStyle(.button)
        .buttonStyle(.plain)
        .menuIndicator(.hidden)
        .frame(maxWidth: .infinity)
        .accessibilityLabel(label)
        .accessibilityValue(selection.wrappedValue)
    }

    private func folderName(_ path: String) -> String { "pasta " + URL(fileURLWithPath: path).lastPathComponent }

    // MARK: Situação

    @ViewBuilder private func details(_ review: GitMergeReview) -> some View {
        if let block = review.block { blockNotice(block, review) } else { forecast(review) }
        if review.block != .sameBranch, review.block != .nothingToMerge {
            if review.pendingInSource > 0, review.canMerge || !review.plan.runsInSourceFolder {
                InlineNotice(tone: .warning, title: "\(files(review.pendingInSource)) sem commit em \(review.plan.source)",
                             detail: "O merge leva só o que está em commit.")
            }
            if review.plan.switchesBranch, review.canMerge {
                InlineNotice(tone: .neutral, title: "A \(folderName(review.plan.folder)) vai para a \(review.plan.destination)",
                             detail: "Ela está em \(review.plan.folderBranch ?? "HEAD destacado") e fica na \(review.plan.destination) depois do merge.")
            }
            commits(review.preview)
        }
        if review.canMerge { options(review) }
    }

    private func forecast(_ review: GitMergeReview) -> some View {
        let preview = review.preview
        let summary = "\(count(preview.commitCount, "commit", "commits")) · \(files(preview.fileCount)) · +\(preview.sum.added) −\(preview.sum.removed)"
        return switch preview.forecast {
        case .clean:
            InlineNotice(tone: .good, title: "Sem conflitos com a \(review.plan.destination)", detail: summary)
        case .conflicts(let paths):
            InlineNotice(tone: .warning, title: "\(files(paths.count)) em conflito",
                         detail: paths.prefix(3).map { URL(fileURLWithPath: $0).lastPathComponent }.joined(separator: " · ")
                             + (paths.count > 3 ? " e mais \(paths.count - 3)" : "")
                             + "\nO merge começa e a tela de conflitos abre no primeiro arquivo. Dá para abortar.\n" + summary)
        case .unknown:
            InlineNotice(tone: .neutral, title: "Não foi possível prever conflitos", detail: "Se houver algum, a tela de conflitos abre.\n" + summary)
        }
    }

    @ViewBuilder private func blockNotice(_ block: GitMergeBlock, _ review: GitMergeReview) -> some View {
        let folder = folderName(review.plan.folder)
        switch block {
        case .sameBranch: InlineNotice(tone: .neutral, title: "Escolha branches diferentes")
        case .nothingToMerge: InlineNotice(tone: .good, title: "\(review.plan.source) já está na \(review.plan.destination)", detail: "Não há commits a levar.")
        case .agentWorking:
            InlineNotice(tone: .error, title: "Uma sessão de agente está trabalhando na \(folder)", detail: "Espere o turno terminar para fazer o merge.") { retry }
        case .operation(let operation):
            InlineNotice(tone: .error, title: "Há um \(operation.rawValue) em andamento na \(folder)", detail: "Conclua ou aborte antes do merge.") { openFolder("Abrir", review) }
        case .uncommitted(let changes):
            InlineNotice(tone: .error, title: "\(files(changes)) sem commit na \(folder)",
                         detail: "Faça commit ou guarde em stash antes do merge.") { openFolder("Ir para o commit", review) }
        }
    }

    private var retry: some View {
        Button("Verificar de novo") { attempt += 1 }.clickableCursor().buttonStyle(GitSmallButtonStyle())
    }

    private func openFolder(_ title: String, _ review: GitMergeReview) -> some View {
        Button(title) {
            dismiss()
            Task { await git.open(review.plan.folder) }
        }
        .clickableCursor()
        .buttonStyle(GitSmallButtonStyle())
    }

    private func commits(_ preview: GitMergePreview) -> some View {
        let shown = preview.commits.prefix(Self.shownCommits)
        return VStack(spacing: 0) {
            ForEach(shown) { revision in
                HStack(spacing: Size.space2) {
                    Text(revision.commit.subject).foregroundStyle(Palette.text).lineLimit(1)
                    Spacer(minLength: Size.space2)
                    Text(GitDates.relative(revision.date)).foregroundStyle(Palette.textSecondary).fixedSize()
                }
                .padding(.horizontal, 10)
                .frame(height: Size.scmRowHeight)
                .accessibilityElement(children: .combine)
                if revision.id != shown.last?.id { Divider().overlay(Palette.separator) }
            }
            if preview.commitCount > shown.count {
                Divider().overlay(Palette.separator)
                Text("e mais \(preview.commitCount - shown.count)").foregroundStyle(Palette.textSecondary)
                    .padding(.horizontal, 10)
                    .frame(maxWidth: .infinity, minHeight: Size.scmRowHeight, alignment: .leading)
            }
        }
        .type(Typo.metadata)
        .gitField(border: Palette.separator)
    }

    // MARK: Depois do merge

    private func options(_ review: GitMergeReview) -> some View {
        let hasConflicts = if case .conflicts = review.preview.forecast { true } else { false }
        return VStack(alignment: .leading, spacing: Size.space2) {
            Text("Depois do merge").type(Typo.metadata).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
            if hasConflicts {
                Text("Com conflitos, envie a \(review.plan.destination) e limpe a branch depois de concluir.")
                    .type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            } else {
                Toggle("Enviar a \(review.plan.destination) ao remoto", isOn: $pushes).clickableCursor()
                switch review.cleanup {
                case .worktreeAndBranch: Toggle("Remover a worktree e excluir a branch", isOn: $cleans).clickableCursor()
                case .branch: Toggle("Excluir a branch \(review.plan.source)", isOn: $cleans).clickableCursor()
                case .blockedByChanges: kept("A worktree tem alterações sem commit")
                case .blockedBySession: kept("Uma sessão do app usa a worktree")
                case nil: EmptyView()
                }
            }
        }
        .toggleStyle(.checkbox)
        .type(Typo.body)
        .foregroundStyle(Palette.text)
        .tint(Palette.accent)
        .disabled(isMerging)
    }

    private func kept(_ reason: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Toggle("Remover a worktree e excluir a branch", isOn: .constant(false)).clickableCursor().disabled(true)
            Text(reason + ", por isso ela continua.").type(Typo.metadata).foregroundStyle(Palette.textSecondary).padding(.leading, 20)
        }
    }

    private var footer: some View {
        HStack(spacing: Size.space2) {
            if isMerging { ProgressView().controlSize(.small).accessibilityLabel("Fazendo merge") }
            Spacer()
            Button("Cancelar", role: .cancel) { dismiss() }
                .clickableCursor()
                .buttonStyle(WSButtonStyle())
                .keyboardShortcut(.cancelAction)
                .disabled(isMerging)
            if review?.block != .nothingToMerge {
                Button(actionLabel) { merge() }
                    .clickableCursor()
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(isMerging || review?.canMerge != true)
            }
        }
        .padding(.horizontal, Size.space4)
        .padding(.vertical, Size.space3)
    }

    private var actionLabel: String {
        if case .conflicts? = review?.preview.forecast { return "Fazer merge e resolver" }
        return destination.isEmpty ? "Fazer merge" : "Fazer merge na \(destination)"
    }

    private func count(_ value: Int, _ one: String, _ many: String) -> String { "\(value) \(value == 1 ? one : many)" }
    private func files(_ value: Int) -> String { count(value, "arquivo", "arquivos") }

    // MARK: Ações

    private func load() async {
        review = nil
        do {
            if branches.isEmpty {
                branches = try await git.references(at: root).filter { $0.kind == .branch }.map(\.name)
            }
            if destination.isEmpty {
                // Mudar o destino refaz a leitura.
                if let standard = git.details[root]?.mergeDestination { destination = standard }
                else { failure = "Escolha a branch de destino." }
                return
            }
            let loaded = try await git.reviewMerge(source, into: destination, at: root)
            guard !Task.isCancelled else { return }
            cleans = false
            review = loaded
        } catch {
            if !Task.isCancelled { failure = error.localizedDescription }
        }
    }

    private func merge() {
        guard let review else { return }
        isMerging = true
        failure = nil
        let hasConflicts = if case .conflicts = review.preview.forecast { true } else { false }
        Task {
            let outcome = await git.merge(review, pushing: pushes && !hasConflicts, cleaning: cleans && !hasConflicts)
            isMerging = false
            switch outcome {
            case .merged, .conflicts: dismiss()
            case .stale:
                failure = "A situação mudou e nada foi feito. Revise e tente de novo."
                attempt += 1
            case .failed:
                failure = git.error ?? "O Git não conseguiu concluir o merge."
                attempt += 1
            }
        }
    }
}
