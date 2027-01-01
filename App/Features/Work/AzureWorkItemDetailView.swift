import SwiftUI
import Domain
import Application

/// Detalhes de um item do Azure Boards, com a mudança de estado (`dialog` do `azure.html`).
struct AzureWorkItemDetailView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    let connector: ConnectorID
    @Bindable var open: OpenWorkItem
    let isOffline: Bool

    private var item: WorkItem { open.item }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: Size.space3) {
                VStack(alignment: .leading, spacing: 6) {
                    WorkItemKindLabel(item: item)
                    Text(item.title).type(Typo.sectionTitle).foregroundStyle(Palette.textEmphasis)
                        .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                        .accessibilityAddTraits(.isHeader)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                IconButton(symbol: "xmark", label: UIText(.workCloseDetails), size: Size.controlMinHeight, iconSize: 12, tint: Palette.text) { dismiss() }
                    .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.border, lineWidth: Size.borderWidth))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(Size.space6)
            line
            // Rola só quando a descrição não cabe.
            ViewThatFits(in: .vertical) {
                content
                ScrollView { content }
            }
            .frame(maxHeight: 440)
            line
            footer.padding(Size.space6)
        }
        .frame(width: Size.workItemDetailWidth)
        .background(Palette.overlay)
        .foregroundStyle(Palette.text)
        .task { await model.loadDetail(of: open, on: connector) }
    }

    private var line: some View { Rectangle().fill(Palette.separator).frame(height: Size.borderWidth) }

    private var content: some View {
        VStack(alignment: .leading, spacing: Size.space6) {
            VStack(alignment: .leading, spacing: Size.space2) {
                Text(UIText(.githubFieldDescription)).type(Typo.bodyEmphasis).foregroundStyle(Palette.textEmphasis).accessibilityAddTraits(.isHeader)
                description
            }
            Grid(alignment: .topLeading, horizontalSpacing: Size.space4, verticalSpacing: Size.space4) {
                GridRow {
                    field(UIText(.workState)) {
                        AzureSelect(label: UIText(.workState), showsLabel: false, options: open.states.map { ($0, .verbatim($0)) }, selection: $open.state)
                            .disabled(isOffline)
                    }
                    field(UIText(.workAssignee)) { value(item.assignee.map(UIText.verbatim) ?? UIText(.workUnassigned)) }
                }
                GridRow {
                    field(UIText(.workProject)) { value(.verbatim(item.scope)) }
                    field(UIText(.workIteration)) {
                        value(open.detail?.iteration.map(UIText.verbatim) ?? (open.isLoading ? UIText(.teamsLoading) : UIText(.workIterationUnknown))).help(open.detail?.iterationPath ?? "")
                    }
                }
            }
            if !item.labels.isEmpty { field(UIText(.workTagsTitle)) { WorkItemTags(tags: item.labels) } }
        }
        .padding(Size.space6)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    @ViewBuilder private var description: some View {
        if let detail = open.detail {
            Text(detail.description.map(UIText.verbatim) ?? UIText(.dashboardNoDescription)).type(Typo.body)
                .foregroundStyle(detail.description == nil ? Palette.textSecondary : Palette.text)
                .fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
        } else if let error = open.error {
            InlineNotice(tone: .warning, title: UIText(.workDetailsFailed), detail: UIText(error)) {
                Button(UIText(.conversationTryAgain)) { Task { await model.loadDetail(of: open, on: connector) } }.buttonStyle(WSButtonStyle(variant: .link))
            }
        } else {
            HStack { ProgressView().controlSize(.small); Text(UIText(.teamsLoading)).type(Typo.metadata) }
        }
    }

    private func field(_ label: UIText, @ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(label).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func value(_ text: UIText) -> some View {
        Text(text).type(Typo.body).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
    }

    private var footer: some View {
        HStack(spacing: Size.space2) {
            if isOffline { Text(UIText(.workReconnectToChangeState)).type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
            Spacer(minLength: 0)
            if let url = item.url {
                Button { openURL(url) } label: {
                    HStack(spacing: Size.space2) {
                        Text(UIText(.workOpenInAzureBoards))
                        Image(systemName: "arrow.up.right").font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                    }
                }
                .buttonStyle(WSButtonStyle())
                .accessibilityLabel(UIText(.workOpenInAzureBoards))
                .accessibilityHint(UIText(.workOpensInBrowser))
            }
            Button(UIText(.panelSave)) { model.saveOpenWorkItem(on: connector) }
                .buttonStyle(WSButtonStyle(variant: .primary))
                .disabled(!open.hasChange || isOffline)
        }
    }
}
