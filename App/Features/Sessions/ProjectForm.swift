import AppKit
import SwiftUI
import Domain

/// Campos de um projeto, iguais ao criar e ao editar: nome, cor e pasta de trabalho.
struct ProjectForm: View {
    @Environment(AppModel.self) private var model
    @Binding var draft: ProjectDraft
    let onCommit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            LabeledField(label: UIText(.sessionName), placeholder: UIText(.sessionProjectName), text: $draft.name, onCommit: onCommit)
                .accessibilityIdentifier("project-name")
            ProjectColorPicker(selection: $draft.color)
            VStack(alignment: .leading, spacing: 6) {
                Text(UIText(.sessionFolder)).type(Typo.label).foregroundStyle(Palette.textSecondary)
                Button(action: choose) {
                    HStack(spacing: Size.space2) {
                        Image(systemName: "folder").foregroundStyle(Palette.textSecondary)
                        Text(draft.folder.map { .verbatim($0.path) } ?? UIText(.sessionChooseFolder))
                            .type(Typo.body)
                            .foregroundStyle(draft.folder == nil ? Palette.textSecondary : Palette.text)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .frame(minHeight: Size.controlHeight)
                    .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                    .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.border.opacity(0.7)))
                    .contentShape(Rectangle())
                }
                .clickableCursor()
                .buttonStyle(.plain)
                .focusRing()
                .help(draft.folder.map { .verbatim($0.path) } ?? UIText(.sessionChooseWorkingFolder))
                .accessibilityLabel(UIText(.sessionChooseProjectFolder))
                .accessibilityValue(draft.folder.map { .verbatim($0.path) } ?? UIText(.sessionNoFolderChosen))
            }
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = model.text(UIText(.sessionChoose))
        panel.message = model.text(UIText(.sessionChooseTheWorkingFolderForThis))
        if panel.runModal() == .OK, let folder = panel.url { draft.choose(folder) }
    }
}
