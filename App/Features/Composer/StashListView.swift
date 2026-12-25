import SwiftUI
import Domain
import Application

/// Rascunhos guardados com ⌘S: restaurar no compositor da sessão atual ou excluir.
struct StashListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: SessionID

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text("Rascunhos guardados").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            if model.sessions.stash.entries.isEmpty {
                Text("Nenhum rascunho guardado. ⌘S guarda o rascunho e o contexto do compositor.")
                    .type(Typo.body).foregroundStyle(Palette.textSecondary)
            }
            ScrollView {
                VStack(alignment: .leading, spacing: Size.space2) {
                    ForEach(model.sessions.stash.entries) { entry in
                        HStack(alignment: .top, spacing: Size.space3) {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(entry.text.isEmpty ? "(só contexto)" : entry.text).type(Typo.body).foregroundStyle(Palette.text).lineLimit(3)
                                Text(detail(entry)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                            }
                            Spacer()
                            Button("Restaurar") {
                                if model.sessions.restoreStashed(sessionID, entry.id) {
                                    model.focusComposerToken += 1
                                    dismiss()
                                }
                            }
                            .buttonStyle(WSButtonStyle(variant: .secondary))
                            .accessibilityLabel("Restaurar rascunho \(entry.text.prefix(40))")
                            IconButton(symbol: "trash", label: "Excluir rascunho \(entry.text.prefix(40))", size: 28) {
                                model.sessions.removeStashed(entry.id)
                            }
                        }
                        .padding(Size.space2)
                        .accessibilityElement(children: .contain)
                    }
                }
            }
            .frame(maxHeight: 360)
            HStack {
                Spacer()
                Button("Fechar") { dismiss() }.buttonStyle(WSButtonStyle(variant: .secondary)).keyboardShortcut(.cancelAction)
            }
        }
        .padding(Size.space6)
        .frame(width: 520)
        .accessibilityIdentifier("draft-stash")
    }

    private func detail(_ entry: StashedDraft) -> String {
        var parts = [entry.sessionTitle, entry.createdAt.formatted(date: .abbreviated, time: .shortened)]
        if !entry.context.isEmpty { parts.append("\(entry.context.count) \(entry.context.count == 1 ? "item" : "itens") de contexto") }
        return parts.joined(separator: " · ")
    }
}
