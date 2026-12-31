import SwiftUI
import Domain
import Application
import Adapters

/// Formulário de novo pull request. O rascunho fica no formulário até a confirmação.
struct PullRequestForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let connector: ConnectorID
    let repositories: [Repository]
    let initial: String?
    @State private var repository = ""
    @State private var branches: [String] = []
    @State private var source = ""
    @State private var target = ""
    @State private var title = ""
    @State private var bodyText = ""
    @State private var isDraft = false
    @State private var error: AppText?

    private var valid: Bool {
        !repository.isEmpty && !source.isEmpty && !target.isEmpty && source != target
            && !title.trimmingCharacters(in: .whitespaces).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text(UIText(.workNewPullRequest)).type(Typo.sectionTitle)
            Picker(UIText(.commonRepository), selection: $repository) {
                ForEach(repositories) { Text($0.scope).tag($0.scope) }
            }
            .clickableCursor()
            HStack {
                Picker(UIText(.workSource), selection: $source) { ForEach(branches, id: \.self) { Text($0).tag($0) } }.clickableCursor()
                Image(systemName: "arrow.right").foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
                Picker(UIText(.commonDestination), selection: $target) { ForEach(branches, id: \.self) { Text($0).tag($0) } }.clickableCursor()
            }
            LabeledField(label: UIText(.githubFieldTitle), placeholder: UIText(.workDescribeChange), text: $title)
            VStack(alignment: .leading, spacing: 6) {
                Text(UIText(.githubFieldDescription)).type(Typo.label).foregroundStyle(Palette.textSecondary)
                TextEditor(text: $bodyText).font(.system(size: 14)).frame(height: 110)
                    .scrollContentBackground(.hidden).padding(6)
                    .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                    .accessibilityLabel(UIText(.githubFieldDescription))
            }
            Toggle(UIText(.workCreateAsDraft), isOn: $isDraft).clickableCursor()
            if source == target && !source.isEmpty {
                Text(UIText(.workSameBranches)).type(Typo.metadata).foregroundStyle(Palette.warning)
            }
            if let error { Text(error).type(Typo.metadata).foregroundStyle(Palette.error) }
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button(UIText(.githubReviewAndCreate)) { submit() }.buttonStyle(WSButtonStyle(variant: .primary)).disabled(!valid)
            }
        }
        .padding(Size.space6).frame(width: 520).background(Palette.overlay)
        .onAppear { repository = initial ?? repositories.first?.scope ?? "" }
        .task(id: repository) { await loadBranches() }
    }

    private func loadBranches() async {
        guard !repository.isEmpty, let port = model.composition.port(connector, (any RepositoriesPort).self) else { return }
        do {
            branches = try await port.listBranches(repository: repository)
            target = repositories.first { $0.scope == repository }?.defaultBranch ?? branches.first ?? ""
            source = branches.first { $0 != target } ?? ""
            error = nil
        } catch {
            self.error = WorkErrorText.describe(error)
        }
    }

    private func submit() {
        guard let port = model.composition.port(connector, (any PullRequestsPort).self) else { return }
        let draft = PullRequestDraft(repository: repository, title: title, body: bodyText, sourceBranch: source,
                                     targetBranch: target, isDraft: isDraft)
        let accepted = model.operations.request(OperationRequest(
            kind: "create-pr", title: AppText("work.createPullRequest", "Criar pull request"), target: "\(repository) · \(source) → \(target)",
            account: model.account(connector), detail: .verbatim("“\(title)”"),
            reconcile: { (try? await port.listPullRequests(repository: draft.repository))?.contains { $0.sourceBranch == draft.sourceBranch } ?? false }) {
                do { _ = try await port.createPullRequest(draft); return .confirmed }
                catch CommandError.timedOut { return .unknown }
                catch { return .recoverableFailure(WorkErrorText.describe(error)) }
            })
        if accepted { dismiss() } else { error = AppText("work.creationPending", "Já existe uma criação igual pendente. Verifique antes de repetir.") }
    }
}

struct IssueForm: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let connector: ConnectorID
    let repositories: [Repository]
    @State private var repository = ""
    @State private var title = ""
    @State private var bodyText = ""

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text(UIText(.githubNewIssue)).type(Typo.sectionTitle)
            Picker(UIText(.commonRepository), selection: $repository) { ForEach(repositories) { Text($0.scope).tag($0.scope) } }.clickableCursor()
            LabeledField(label: UIText(.githubFieldTitle), placeholder: UIText(.workIssueSummary), text: $title)
            VStack(alignment: .leading, spacing: 6) {
                Text(UIText(.githubFieldDescription)).type(Typo.label).foregroundStyle(Palette.textSecondary)
                TextEditor(text: $bodyText).font(.system(size: 14)).frame(height: 110)
                    .scrollContentBackground(.hidden).padding(6)
                    .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                    .accessibilityLabel(UIText(.githubFieldDescription))
            }
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button(UIText(.githubReviewAndCreate)) { submit() }.buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(repository.isEmpty || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Size.space6).frame(width: 520).background(Palette.overlay)
        .onAppear { repository = repositories.first?.scope ?? "" }
    }

    private func submit() {
        guard let port = model.composition.port(connector, (any WorkItemsPort).self) else { return }
        let draft = WorkItemDraft(scope: repository, title: title, body: bodyText)
        model.operations.request(OperationRequest(kind: "create-issue", title: AppText("work.createIssue", "Criar issue"), target: repository,
                                                  account: model.account(connector), detail: .verbatim("“\(title)”")) {
            do { _ = try await port.createWorkItem(draft); return .confirmed }
            catch CommandError.timedOut { return .unknown }
            catch { return .recoverableFailure(WorkErrorText.describe(error)) }
        })
        dismiss()
    }
}
