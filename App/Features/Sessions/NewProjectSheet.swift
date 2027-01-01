import SwiftUI
import Domain

/// Formulário de projeto novo. Abre com uma cor que nenhum projeto usa.
struct NewProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var draft = ProjectDraft()

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text(UIText(.sessionNewProject)).type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            ProjectForm(draft: $draft, onCommit: create)
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button(UIText(.sessionCreateProject), action: create).buttonStyle(WSButtonStyle(variant: .primary)).disabled(!draft.isComplete)
            }
        }
        .padding(Size.space6).frame(width: 440).background(Palette.overlay)
        .onAppear { draft.color = draft.color ?? model.sessions.suggestedProjectColor }
    }

    private func create() {
        if model.createProject(draft) { dismiss() }
    }
}
