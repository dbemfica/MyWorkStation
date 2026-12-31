import SwiftUI
import Domain
import Application

/// Nova issue por texto livre, com pré-visualização editável antes da confirmação.
struct IssueComposer: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var area = model.gitHub
        VStack(alignment: .leading, spacing: Size.space3) {
            TextField(UIText(.githubNewIssuePlaceholder), text: $area.promptText, axis: .vertical)
                .textFieldStyle(.plain)
                .type(Typo.composer)
                .lineLimit(2...8)
                .accessibilityLabel(UIText(.githubNewIssueDescription))
                .accessibilityIdentifier("github-prompt")
            HStack {
                Text(UIText(.githubNewLineHint)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                Spacer()
                Button(UIText(.githubCreatePreview), systemImage: "plus") { preview() }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(area.promptText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .onSubmit(preview)
        .padding(Size.space4)
        .surface()
        .padding(.bottom, Size.space3)
        if let draft = area.draft { previewPanel(draft) }
    }

    private func preview() {
        if !model.gitHub.makePreview() { model.showToast(UIText(.githubTitleRequired)) }
    }

    private func previewPanel(_ draft: IssueDraft) -> some View {
        let area = model.gitHub
        let title = Binding(get: { area.draft?.title ?? "" }, set: { area.draft?.title = $0 })
        let bodyText = Binding(get: { area.draft?.body ?? "" }, set: { area.draft?.body = $0 })
        let labels = Binding(get: { area.draft?.labels ?? [] }, set: { area.draft?.labels = $0 })
        return GitHubPanel(title: UIText(.githubIssuePreview)) {
            if !area.unknownLabels.isEmpty {
                InlineNotice(tone: .warning, title: UIText(.githubUnknownLabels),
                             detail: UIText(.githubUnknownLabelsHint(labels: area.unknownLabels.map { "#\($0)" }.joined(separator: ", "))))
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: Size.space4) {
                    fields(title, bodyText, labels).frame(minWidth: 320)
                    card(draft).frame(minWidth: 240, maxWidth: 340)
                }
                VStack(alignment: .leading, spacing: Size.space4) { fields(title, bodyText, labels); card(draft) }
            }
            HStack {
                Spacer()
                Button(UIText(.githubDiscardPreview)) { area.discardPreview() }.buttonStyle(WSButtonStyle())
                Button(UIText(.githubReviewAndCreate), systemImage: "checkmark") { model.requestIssueCreation() }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(draft.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || model.isGitHubOffline)
            }
        }
    }

    private func fields(_ title: Binding<String>, _ bodyText: Binding<String>, _ labels: Binding<[String]>) -> some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            LabeledField(label: UIText(.githubFieldTitle), placeholder: UIText(.githubIssueSummary), text: title)
            LabeledEditor(label: UIText(.githubFieldDescription), text: bodyText)
            LabelPicker(available: model.gitHub.labels, selection: labels)
        }
    }

    private func card(_ draft: IssueDraft) -> some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            Text(UIText(.githubNewIssue)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            Text(draft.title.isEmpty ? UIText(.githubUntitled) : .verbatim(draft.title)).type(Typo.bodyEmphasis)
            Text(draft.body.isEmpty ? UIText(.dashboardNoDescription) : .verbatim(draft.body)).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(8)
            IssueTags(labels: draft.labels)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 9).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: 9).stroke(Palette.border, lineWidth: Size.borderWidth))
        .accessibilityElement(children: .combine)
        .accessibilityLabel(UIText(.githubNewIssueCard(title: draft.title)))
    }
}
