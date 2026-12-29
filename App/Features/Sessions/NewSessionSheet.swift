import SwiftUI
import Domain
import Application

/// Escolha do projeto da sessão nova. Um clique na opção cria a sessão.
struct NewSessionSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var projectToRename: LocalProject?
    @State private var projectName = ""

    /// Acima desta quantidade, a lista rola em vez de esticar a folha.
    private static let visibleProjects = 5

    var body: some View {
        let projects = model.sessions.projects.byRecentUse
        VStack(alignment: .leading, spacing: Size.space4) {
            Text("Nova sessão").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            Text("Escolha o projeto em que o agente vai trabalhar.")
                .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            if projects.count > Self.visibleProjects {
                ScrollView { options(projects) }.frame(height: 380)
            } else {
                options(projects)
            }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
            }
        }
        .padding(Size.space6).frame(width: 440).background(Palette.overlay)
        .alert("Renomear projeto", isPresented: Binding(
            get: { projectToRename != nil },
            set: { if !$0 { projectToRename = nil } }
        ), presenting: projectToRename) { project in
            TextField("Nome do projeto", text: $projectName)
            Button("Cancelar", role: .cancel) {}
            Button("Renomear") { model.sessions.renameProject(project.id, name: projectName) }
                .disabled(projectName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }

    private func options(_ projects: [LocalProject]) -> some View {
        let hasColors = projects.contains { $0.color != nil }
        return GroupedList {
            ListRow(symbol: "bubble.left", title: "Sem projeto", detail: "Sessão sem pasta de trabalho",
                    reservesProjectColor: hasColors) { create(in: nil) }
            ForEach(projects) { project in
                ListRow(symbol: "folder", title: project.name, detail: project.workingDirectory,
                        projectColor: project.color, reservesProjectColor: hasColors) { create(in: project.id) }
                    .contextMenu {
                        Button("Renomear projeto…") {
                            projectName = project.name
                            projectToRename = project
                        }
                    }
            }
        }
    }

    private func create(in project: ProjectID?) {
        dismiss()
        model.newSession(in: project)
    }
}
