import AppKit
import SwiftUI
import Domain

/// Formulário de projeto novo: nome e pasta de trabalho.
struct NewProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ProjectDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text("Novo projeto").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            LabeledField(label: "Nome", placeholder: "Nome do projeto", text: $draft.name, onCommit: create)
                .accessibilityIdentifier("project-name")
            VStack(alignment: .leading, spacing: 6) {
                Text("Pasta").type(Typo.label).foregroundStyle(Palette.textSecondary)
                Button(action: choose) {
                    HStack(spacing: Size.space2) {
                        Image(systemName: "folder").foregroundStyle(Palette.textSecondary)
                        Text(draft.folder?.path ?? "Escolher pasta…")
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
                .help(draft.folder?.path ?? "Escolher a pasta de trabalho das sessões deste projeto")
                .accessibilityLabel("Escolher pasta do projeto")
                .accessibilityValue(draft.folder?.path ?? "Nenhuma pasta escolhida")
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Criar projeto", action: create).buttonStyle(WSButtonStyle(variant: .primary)).disabled(!draft.isComplete)
            }
        }
        .padding(Size.space6).frame(width: 440).background(Palette.overlay)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Escolher"
        panel.message = "Escolha a pasta de trabalho das sessões deste projeto."
        if panel.runModal() == .OK, let folder = panel.url { draft.choose(folder) }
    }

    private func create() {
        if model.createProject(draft) { dismiss() }
    }
}
