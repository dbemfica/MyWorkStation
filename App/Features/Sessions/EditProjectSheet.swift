import SwiftUI
import Domain

/// Edição de um projeto: nome, cor e pasta. As sessões dele acompanham a mudança.
struct EditProjectSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    private let project: LocalProject
    @State private var draft: ProjectDraft
    @State private var isBlocked = false

    init(project: LocalProject) {
        self.project = project
        _draft = State(initialValue: ProjectDraft(project: project))
    }

    private var movesFolder: Bool { draft.folder?.standardizedFileURL.path != project.workingDirectory }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text("Editar projeto").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            ProjectForm(draft: $draft, onCommit: save)
            if isBlocked {
                InlineNotice(tone: .error, title: "A pasta não foi trocada.",
                             detail: "Há uma sessão deste projeto em execução ou aguardando ação. Espere ela terminar ou interrompa-a e salve de novo.") {}
            } else if movesFolder {
                Text("As sessões deste projeto passam a trabalhar na pasta nova. Nas que já têm conversa, o agente começa outra e recebe um resumo do histórico.")
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Salvar", action: save).buttonStyle(WSButtonStyle(variant: .primary)).disabled(!draft.isComplete)
            }
        }
        .padding(Size.space6).frame(width: 440).background(Palette.overlay)
        .onChange(of: draft) { isBlocked = false }
    }

    private func save() {
        guard draft.isComplete else { return }
        switch model.updateProject(project.id, with: draft) {
        case .saved, .invalid: dismiss()
        case .sessionActive: isBlocked = true
        }
    }
}
