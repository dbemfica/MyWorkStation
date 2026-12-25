import SwiftUI
import Domain

/// Stashes na barra lateral. Clicar aplica e mantém; os botões aplicam e removem ou excluem.
struct GitStashSection: View {
    @Environment(AppModel.self) private var model
    let root: String

    var body: some View {
        let git = model.git
        let screen = git.screen
        let details = git.details[root]
        let stashes = details?.stashes ?? []
        let isCollapsed = screen.collapsedSections.contains(.stashes)
        GitSectionHeader(title: "Stashes", count: stashes.count, isCollapsed: isCollapsed, toggle: { screen.toggle(.stashes) }) {
            GitRowButton(symbol: "plus", label: "Guardar em stash…") { screen.sheet = .newStash }
        }
        if !isCollapsed {
            if stashes.isEmpty { GitEmptyLine(text: "Nenhum stash guardado.") }
            ForEach(stashes) { stash in
                GitStashRow(root: root, stash: stash, date: details?.stashDates[stash.commit])
            }
        }
    }
}

private struct GitStashRow: View {
    @Environment(AppModel.self) private var model
    let root: String
    let stash: GitStash
    let date: Date?
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: Size.space2) {
            Button { run(.apply(stash, remove: false)) } label: {
                HStack(spacing: Size.space2) {
                    Image(systemName: "archivebox").font(.system(size: 12)).foregroundStyle(Palette.info).frame(width: 16)
                    VStack(alignment: .leading, spacing: 0) {
                        Text(stash.message).type(Typo.metadata).foregroundStyle(Palette.text).lineLimit(1)
                        Text([stash.id, date.map(GitDates.relative)].compactMap(\.self).joined(separator: " · "))
                            .type(Typo.caption).foregroundStyle(Palette.textTertiary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel("Aplicar stash \(stash.message)")
            GitRowButton(symbol: "tray.and.arrow.up", label: "Aplicar e remover") { run(.apply(stash, remove: true)) }
            GitRowButton(symbol: "trash", label: "Excluir stash…", action: drop)
        }
        .disabled(model.git.busy.contains(root))
        .padding(.leading, 18)
        .padding(.trailing, Size.space2)
        .frame(height: 40)
        .background(isHovering ? Palette.hover : .clear)
        .onHover { isHovering = $0 }
        .help("Aplicar e manter “\(stash.message)”")
        .contextMenu {
            Button("Aplicar") { run(.apply(stash, remove: false)) }
            Button("Aplicar e remover") { run(.apply(stash, remove: true)) }
            Button("Ver conteúdo…") { model.git.screen.sheet = .stashes }
            Divider()
            Button("Excluir…", role: .destructive, action: drop)
        }
    }

    private func run(_ action: GitStashAction) { Task { await model.git.updateStash(action, at: root) } }

    private func drop() { model.git.screen.confirmation = GitConfirmation(root: root, kind: .dropStash(stash)) }
}

struct GitNewStashView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let root: String
    @State private var message = ""
    @State private var includesUntracked = true

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            SectionTitle(text: "Guardar em stash")
            Text("As alterações saem da pasta e ficam guardadas no Git até você aplicá-las de novo.")
                .type(Typo.body).foregroundStyle(Palette.textSecondary)
            LabeledField(label: "Mensagem (opcional)", placeholder: "O que você estava fazendo", text: $message, onCommit: save)
            Toggle("Incluir arquivos não rastreados", isOn: $includesUntracked).clickableCursor().type(Typo.body)
            HStack {
                Spacer()
                Button("Cancelar", role: .cancel) { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Guardar", action: save).buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(model.git.busy.contains(root))
            }
        }
        .padding(Size.space5)
        .frame(width: 440)
        .background(Palette.surface)
    }

    private func save() {
        dismiss()
        Task { await model.git.updateStash(.save(message, includeUntracked: includesUntracked), at: root) }
    }
}

enum GitDates {
    /// "há 2 h": curto, para caber ao lado do nome.
    static func relative(_ date: Date) -> String {
        guard date.timeIntervalSinceNow < -60 else { return "agora" }
        return date.formatted(.relative(presentation: .numeric, unitsStyle: .narrow).locale(Locale(identifier: "pt_BR")))
    }
}
