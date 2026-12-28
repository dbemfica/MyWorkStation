import SwiftUI
import AppKit
import Domain
import Application

/// Folhas da Fase 5 abertas a partir da sessão.
enum WorkspaceSheet: Identifiable {
    case details(SessionID)
    case changes(SessionID, ChangeScope)
    case turnDiff(PatchFile)
    case commit(SessionID)
    case pullRequest(SessionID)
    case newWorktree
    case newSession
    case newProject
    case editProject(LocalProject)

    var id: String {
        switch self {
        case .details(let id): "details-\(id)"
        case .changes(let id, let scope): "changes-\(id)-\(scope)"
        case .turnDiff(let file): "turn-diff-\(file.path)"
        case .commit(let id): "commit-\(id)"
        case .pullRequest(let id): "pr-\(id)"
        case .newWorktree: "worktree"
        case .newSession: "new-session"
        case .newProject: "new-project"
        case .editProject(let project): "edit-project-\(project.id.rawValue)"
        }
    }
}

enum WorkspaceErrorText {
    static func describe(_ error: Error) -> String {
        if let normalized = error as? NormalizedError {
            return [normalized.message, normalized.recovery].compactMap { $0 }.joined(separator: " ")
        }
        return (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }
}

// MARK: Anexos

extension AppModel {
    /// Imagens viram anexos de imagem; outros arquivos e pastas entram no contexto como caminho.
    func attach(_ urls: [URL], to id: SessionID) {
        for url in urls {
            if !url.hasDirectoryPath, AttachmentPolicy.imageMediaType(forExtension: url.pathExtension) != nil {
                do {
                    let attachment = try images.importImage(at: url)
                    if let rejection = sessions.addAttachment(id, attachment) { showToast(rejection.message) }
                } catch {
                    showToast(WorkspaceErrorText.describe(error))
                }
            } else {
                sessions.addContext(id, ContextItem(kind: .file, source: nil, title: url.lastPathComponent,
                                                    externalID: url.path, scope: url.deletingLastPathComponent().path))
            }
        }
    }

    func attachImage(_ data: Data, to id: SessionID) {
        do {
            let attachment = try images.importImageData(data, name: "Imagem colada")
            if let rejection = sessions.addAttachment(id, attachment) { showToast(rejection.message) }
        } catch {
            showToast(WorkspaceErrorText.describe(error))
        }
    }

    func attachPastedText(_ text: String, to id: SessionID) {
        if let rejection = sessions.addAttachment(id, .pastedText(text)) {
            showToast(rejection.message)
        } else {
            showToast("Texto grande colado como anexo.")
        }
    }

    func chooseAttachments(for id: SessionID) {
        let panel = NSOpenPanel()
        panel.canChooseFiles = true
        panel.canChooseDirectories = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Anexar"
        panel.message = "Imagens vão como imagem; outros arquivos vão como caminho para o agente."
        guard panel.runModal() == .OK else { return }
        attach(panel.urls, to: id)
    }
}

/// Anexos do compositor, com remoção.
struct AttachmentStrip: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    var body: some View {
        if !session.draftAttachments.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Size.space2) {
                    ForEach(session.draftAttachments) { item in
                        AttachmentChip(attachment: item) { model.sessions.removeAttachment(session.id, item.id) }
                    }
                }
            }
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Anexos da mensagem, \(session.draftAttachments.count)")
            .accessibilityIdentifier("composer-attachments")
        }
    }
}

struct AttachmentChip: View {
    let attachment: Attachment
    var onRemove: (() -> Void)?

    var body: some View {
        HStack(spacing: Size.space1) {
            if attachment.kind == .image, let path = attachment.path {
                ThumbnailView(source: .file(path: path, byteCount: attachment.byteCount), box: CGSize(width: 20, height: 20), fills: true) { image in
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: 20, height: 20)
                            .clipShape(RoundedRectangle(cornerRadius: 4))
                    } else {
                        Image(systemName: "photo").frame(width: 20, height: 20)
                    }
                }
                .accessibilityHidden(true)
            } else {
                Image(systemName: attachment.kind == .image ? "photo" : "doc.plaintext").accessibilityHidden(true)
            }
            Text(attachment.name).type(Typo.caption).lineLimit(1)
            Text(ByteCountFormatter.string(fromByteCount: Int64(attachment.byteCount), countStyle: .file))
                .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            if let onRemove {
                Button { onRemove() } label: { Image(systemName: "xmark").font(.system(size: 9, weight: .bold)) }
                    .clickableCursor()
                    .buttonStyle(.plain)
                    .accessibilityLabel("Remover anexo \(attachment.name)")
            }
        }
        .padding(.horizontal, Size.space2)
        .padding(.vertical, 4)
        .background(Capsule().fill(Palette.rail))
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(attachment.kind == .image ? "Imagem" : "Texto colado"): \(attachment.name)")
    }
}

/// Anexos de uma mensagem enviada: quantidade e miniaturas de tamanho fixo, que não movem a conversa ao carregar.
struct AttachmentGroup: View {
    let attachments: [Attachment]

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            if attachments.count > 1 {
                Text("\(attachments.count) anexos").type(Typo.sessionInfo).foregroundStyle(Palette.textSecondary)
                    .accessibilityAddTraits(.isHeader)
            }
            WrappingRow(spacing: Size.space2) {
                ForEach(attachments) { AttachmentTile(attachment: $0) }
            }
        }
        .padding(.top, Size.space1)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Anexos da mensagem, \(attachments.count)")
    }
}

private struct AttachmentTile: View {
    static let preview = CGSize(width: 112, height: 72)
    let attachment: Attachment

    private var kindLabel: String { attachment.kind == .image ? "Imagem" : "Texto colado" }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            preview
                .frame(width: Self.preview.width, height: Self.preview.height)
                .background(Palette.codeBackground)
                .clipShape(RoundedRectangle(cornerRadius: Size.radiusControl))
                .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.componentBorder))
            Text(attachment.name).type(Typo.caption).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
            Text("\(kindLabel) · \(ByteCountFormatter.string(fromByteCount: Int64(attachment.byteCount), countStyle: .file))")
                .type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
        }
        .frame(width: Self.preview.width, alignment: .leading)
        .help(attachment.name)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(kindLabel): \(attachment.name)")
    }

    @ViewBuilder private var preview: some View {
        if attachment.kind == .image, let path = attachment.path {
            ThumbnailView(source: .file(path: path, byteCount: attachment.byteCount), box: Self.preview, fills: true) { image in
                if let image {
                    Image(decorative: image, scale: 1).resizable().scaledToFill()
                } else {
                    symbol("photo")
                }
            }
        } else {
            symbol(attachment.kind == .image ? "photo" : "doc.plaintext")
        }
    }

    private func symbol(_ name: String) -> some View {
        Image(systemName: name).font(.system(size: Size.iconDefault)).foregroundStyle(Palette.textSecondary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// Itens em linha, que passam para a linha de baixo quando não cabem. A largura é só a necessária.
struct WrappingRow: Layout {
    let spacing: CGFloat

    private func place(_ subviews: Subviews, width: CGFloat) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = [], x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, used: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            used = max(used, x + size.width)
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
        }
        return (CGSize(width: used, height: y + rowHeight), origins)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, width: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, origin) in zip(subviews, place(subviews, width: bounds.width).origins) {
            view.place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }
}

// MARK: Mudanças

struct ChangesView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: SessionID
    @State var scope: ChangeScope
    /// Dentro do painel direito: lista acima do diff, sem botão Fechar.
    var embedded = false
    @State private var files: [PatchFile] = []
    @State private var selected: String?
    @State private var error: String?
    @State private var loading = false
    @State private var commenting: (line: Int, code: String)?
    @State private var prepared: (path: String, document: GitDiffDocument)?
    @State private var comment = ""

    private var session: AgentSession? { model.sessions.info(sessionID) }

    private var scopeChoice: Binding<Int> {
        Binding(get: {
            switch scope {
            case .turn: 0
            case .session: 1
            case .uncommitted: 2
            }
        }, set: { value in
            switch value {
            case 0: if let last = lastTurnMessage { scope = .turn(last) }
            case 1: scope = .session
            default: scope = .uncommitted
            }
        })
    }

    private var lastTurnMessage: UUID? {
        if case .turn(let id) = scope { return id }
        return session?.fileCheckpoints.last?.messageID
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            HStack {
                Text("Mudanças").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Picker("Comparar", selection: scopeChoice) {
                    if lastTurnMessage != nil { Text("Do turno").tag(0) }
                    Text("Da sessão").tag(1)
                    Text("Não commitadas").tag(2)
                }
                .clickableCursor()
                .pickerStyle(.segmented)
                .fixedSize()
                .accessibilityIdentifier("changes-scope")
            }
            if let error {
                Text(error).type(Typo.body).foregroundStyle(Palette.textSecondary)
            } else if loading {
                ProgressView().controlSize(.small)
            } else if files.isEmpty {
                Text("Nenhuma mudança.").type(Typo.body).foregroundStyle(Palette.textSecondary)
            } else {
                let layout = embedded ? AnyLayout(VStackLayout(alignment: .leading, spacing: Size.space3))
                                      : AnyLayout(HStackLayout(alignment: .top, spacing: Size.space3))
                layout {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 2) {
                            ForEach(files, id: \.path) { file in
                                fileRow(file)
                            }
                        }
                    }
                    .frame(width: embedded ? nil : 260)
                    .frame(maxHeight: embedded ? 160 : .infinity)
                    .accessibilityElement(children: .contain)
                    .accessibilityIdentifier("changes-files")
                    detail.frame(minWidth: embedded ? nil : 420, maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            HStack {
                Text("Clique numa linha adicionada ou de contexto para comentar; o comentário vai ao compositor como citação.")
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary)
                Spacer()
                if !embedded {
                    Button("Fechar") { dismiss() }.buttonStyle(WSButtonStyle(variant: .secondary)).keyboardShortcut(.cancelAction)
                }
            }
        }
        .padding(embedded ? Size.space3 : Size.space6)
        .frame(minWidth: embedded ? nil : 820, minHeight: embedded ? nil : 520)
        .task(id: scopeKey) { await load() }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("changes-view")
    }

    private var scopeKey: String { "\(scope)" }

    private func fileRow(_ file: PatchFile) -> some View {
        let isSelected = (selected ?? files.first?.path) == file.path
        return Button { selected = file.path } label: {
            HStack(spacing: Size.space2) {
                Image(systemName: symbol(file.status)).foregroundStyle(tone(file.status)).accessibilityHidden(true)
                Text(file.path).lineLimit(1).truncationMode(.middle)
                Spacer()
                Text("+\(file.additions) −\(file.deletions)").type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            .padding(.horizontal, Size.space2)
            .padding(.vertical, Size.space1)
            .background(isSelected ? Palette.accent.opacity(0.15) : Color.clear, in: RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .accessibilityLabel("\(file.path), \(label(file.status)), \(file.additions) linhas adicionadas, \(file.deletions) removidas")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    @ViewBuilder private var detail: some View {
        if let file = files.first(where: { $0.path == selected }) ?? files.first {
            VStack(alignment: .leading, spacing: Size.space2) {
                if file.isBinary {
                    Text("Arquivo binário").type(Typo.body)
                } else {
                    diff(file)
                }
                if let commenting {
                    HStack(spacing: Size.space2) {
                        Text("\(file.path):\(commenting.line)").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                        TextField("Comentário sobre a linha", text: $comment)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("line-comment")
                            .onSubmit { addComment(file) }
                        Button("Citar") { addComment(file) }.buttonStyle(WSButtonStyle(variant: .primary))
                        Button("Cancelar") { self.commenting = nil }.buttonStyle(WSButtonStyle(variant: .secondary))
                    }
                }
            }
        }
    }

    /// Preparado em outra thread; enquanto não fica pronto, o diff do arquivo anterior não aparece.
    private func diff(_ file: PatchFile) -> some View {
        Group {
            if let prepared, prepared.path == file.path, prepared.document.patch == file.patch {
                let document = prepared.document
                if document.isTooLarge {
                    Text("Diferença grande demais para exibir aqui.").type(Typo.body).foregroundStyle(Palette.textSecondary)
                } else {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 0) {
                            ForEach(document.unifiedRows) { row in
                                switch row {
                                case .header(let hunk):
                                    Text(document.hunks[hunk].title).font(.system(.caption, design: .monospaced)).foregroundStyle(Palette.textSecondary)
                                        .padding(.vertical, 2)
                                case .line(let hunk, let offset):
                                    let line = document.hunks[hunk].lines[offset]
                                    DiffLineRow(line: line.source, text: line.text) {
                                        guard let number = line.source.newNumber, line.source.kind != .removed else { return }
                                        commenting = (number, line.source.text)
                                        comment = ""
                                    }
                                case .pair, .editor: EmptyView()
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            } else {
                ProgressView().controlSize(.small)
            }
        }
        .task(id: [file.path, file.patch]) {
            let document = await GitDiffDocument.prepare(file.patch, path: file.path)
            if !Task.isCancelled { prepared = (file.path, document) }
        }
    }

    private func addComment(_ file: PatchFile) {
        guard let commenting else { return }
        model.sessions.addContext(sessionID, .lineComment(path: file.path, line: commenting.line, code: commenting.code, comment: comment))
        self.commenting = nil
        model.showToast("Comentário citado no compositor.")
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            files = try await model.workspace.changes(sessionID, scope)
            selected = files.first?.path
            error = nil
        } catch {
            files = []
            self.error = WorkspaceErrorText.describe(error)
        }
    }

    private func symbol(_ status: PatchFile.Status) -> String {
        switch status {
        case .added: "plus.circle"
        case .deleted: "minus.circle"
        case .modified: "pencil.circle"
        case .renamed: "arrow.right.circle"
        }
    }

    private func tone(_ status: PatchFile.Status) -> Color {
        switch status {
        case .added: Palette.success
        case .deleted: Palette.error
        default: Palette.textSecondary
        }
    }

    private func label(_ status: PatchFile.Status) -> String {
        switch status {
        case .added: "novo"
        case .deleted: "apagado"
        case .modified: "alterado"
        case .renamed: "renomeado"
        }
    }
}

struct DiffLineRow: View {
    let line: GitDiff.Line
    /// Texto da linha com cores.
    let text: AttributedString
    let onComment: () -> Void

    var body: some View {
        let prefix = switch line.kind {
        case .added: "+"
        case .removed: "−"
        case .context: " "
        case .note: ""
        }
        Button(action: onComment) {
            HStack(alignment: .top, spacing: Size.space2) {
                Text(line.newNumber.map(String.init) ?? "").frame(width: 36, alignment: .trailing)
                    .foregroundStyle(Palette.textSecondary)
                Text(AttributedString(prefix) + text).frame(maxWidth: .infinity, alignment: .leading)
            }
            .font(.system(.body, design: .monospaced))
            .padding(.vertical, 1)
            .background(background)
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .disabled(line.kind == .removed || line.kind == .note)
        .accessibilityLabel("\(kindLabel) linha \(line.newNumber.map(String.init) ?? ""): \(line.text)")
        .accessibilityHint(line.kind == .removed ? "" : "Comentar esta linha")
    }

    private var background: Color {
        switch line.kind {
        case .added: Palette.success.opacity(0.12)
        case .removed: Palette.error.opacity(0.12)
        default: .clear
        }
    }

    private var kindLabel: String {
        switch line.kind {
        case .added: "Adicionada,"
        case .removed: "Removida,"
        default: ""
        }
    }
}

// MARK: Commit

struct CommitSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: SessionID
    @State private var message = ""
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text("Commit da sessão").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            Text("Inclui todas as mudanças da pasta da sessão (git add -A).").type(Typo.caption).foregroundStyle(Palette.textSecondary)
            TextEditor(text: $message).font(.system(size: 14)).frame(height: 120)
                .scrollContentBackground(.hidden).padding(6)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                .accessibilityLabel("Mensagem do commit")
                .accessibilityIdentifier("commit-message")
            if let error { Text(error).type(Typo.metadata).foregroundStyle(Palette.error) }
            HStack {
                Button("Gerar com o agente", systemImage: "sparkles") { generate() }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .disabled(working || !model.workspace.canGenerate(for: sessionID))
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Commit") { commit() }.buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(working || message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Size.space6).frame(width: 520).background(Palette.overlay)
    }

    private func generate() {
        working = true
        Task {
            defer { working = false }
            do { message = try await model.workspace.generate(.commitMessage, for: sessionID) }
            catch { self.error = WorkspaceErrorText.describe(error) }
        }
    }

    private func commit() {
        working = true
        Task {
            defer { working = false }
            do {
                try await model.workspace.commit(sessionID, message: message)
                dismiss()
            } catch {
                self.error = WorkspaceErrorText.describe(error)
            }
        }
    }
}

// MARK: Pull request

struct SessionPullRequestSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: SessionID
    @State private var target: PullRequestTarget?
    @State private var title = ""
    @State private var bodyText = ""
    @State private var isDraft = false
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text("Abrir pull request").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            if let target {
                Text("\(target.repository) · \(target.sourceBranch) → \(target.targetBranch)").type(Typo.metadata)
                    .foregroundStyle(Palette.textSecondary)
                LabeledField(label: "Título", placeholder: "Resumo da mudança", text: $title)
                VStack(alignment: .leading, spacing: 6) {
                    Text("Descrição").type(Typo.label).foregroundStyle(Palette.textSecondary)
                    TextEditor(text: $bodyText).font(.system(size: 14)).frame(height: 140)
                        .scrollContentBackground(.hidden).padding(6)
                        .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                        .accessibilityLabel("Descrição")
                }
                Toggle("Criar como rascunho", isOn: $isDraft).clickableCursor()
                Text("Envie a branch antes (Opções da sessão → Enviar branch).").type(Typo.caption).foregroundStyle(Palette.textSecondary)
            } else if error == nil {
                ProgressView().controlSize(.small)
            }
            if let error { Text(error).type(Typo.metadata).foregroundStyle(Palette.error) }
            HStack {
                Button("Gerar com o agente", systemImage: "sparkles") { generate() }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .disabled(working || target == nil || !model.workspace.canGenerate(for: sessionID))
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Revisar e criar") { submit() }.buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(target == nil || title.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Size.space6).frame(width: 560).background(Palette.overlay)
        .task {
            do { target = try await model.workspace.pullRequestTarget(sessionID) }
            catch { self.error = WorkspaceErrorText.describe(error) }
        }
    }

    private func generate() {
        working = true
        Task {
            defer { working = false }
            do {
                let parsed = AuxiliaryText.pullRequest(from: try await model.workspace.generate(.pullRequest, for: sessionID))
                title = parsed.title
                bodyText = parsed.body
            } catch {
                self.error = WorkspaceErrorText.describe(error)
            }
        }
    }

    private func submit() {
        guard let target else { return }
        let (model, id, title, body, draft) = (model, sessionID, title, bodyText, isDraft)
        dismiss()
        // A confirmação abre depois que esta folha fecha (uma folha por vez).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
            if !model.workspace.requestPullRequest(id, target: target, title: title, body: body, isDraft: draft) {
                model.showToast("Já existe uma criação igual pendente ou faltam dados. Verifique antes de repetir.")
            }
        }
    }
}

// MARK: Nova sessão em worktree

struct NewWorktreeSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var folder = ""
    @State private var branch = AuxiliaryText.branchName(from: "nova sessão")
    @State private var error: String?
    @State private var working = false

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text("Nova sessão em worktree").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            Text("O app cria um worktree com branch própria numa pasta dele; a sessão trabalha lá sem mexer no seu checkout.")
                .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            HStack(alignment: .bottom) {
                LabeledField(label: "Repositório", placeholder: "/caminho/do/repositório", text: $folder)
                    .accessibilityIdentifier("worktree-folder")
                Button("Escolher…") { choose() }.buttonStyle(WSButtonStyle(variant: .secondary))
            }
            LabeledField(label: "Branch", placeholder: "sessao/minha-tarefa", text: $branch)
                .accessibilityIdentifier("worktree-branch")
            if !branch.isEmpty, !AuxiliaryText.isValidBranch(branch) {
                Text("Nome de branch inválido.").type(Typo.metadata).foregroundStyle(Palette.warning)
            }
            if let error { Text(error).type(Typo.metadata).foregroundStyle(Palette.error) }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle()).keyboardShortcut(.cancelAction)
                Button("Criar sessão") { create() }.buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(working || folder.isEmpty || !AuxiliaryText.isValidBranch(branch))
            }
        }
        .padding(Size.space6).frame(width: 540).background(Palette.overlay)
        .onAppear { folder = model.sessions.selectedSession?.worktree?.repositoryRoot ?? model.sessions.selectedSession?.workingDirectory ?? "" }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Escolher"
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }

    private func create() {
        working = true
        Task {
            defer { working = false }
            do {
                let project = URL(fileURLWithPath: folder).lastPathComponent
                let id = try await model.workspace.createSessionInWorktree(from: folder, project: project, branch: branch)
                model.sessions.selectedSessionID = id
                model.connectors.navigate(to: .agents)
                model.focusComposerToken += 1
                dismiss()
            } catch {
                self.error = WorkspaceErrorText.describe(error)
            }
        }
    }
}

// MARK: PR ligado à sessão

struct LinkedPullRequestPill: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession

    var body: some View {
        if let linked = session.linkedPullRequest {
            let pr = linked.pullRequest
            Button {
                if let url = pr.url { NSWorkspace.shared.open(url) }
            } label: {
                Pill(text: "PR #\(pr.number) · \(state(pr.state))\(checks(pr.checks))", symbol: "arrow.triangle.pull", tone: tone(pr))
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .help(pr.title)
            .accessibilityLabel("Pull request \(pr.number), \(state(pr.state))\(checks(pr.checks)). Abrir no navegador")
            .task(id: session.id) { await model.workspace.refreshLinkedPullRequest(session.id) }
        }
    }

    private func state(_ s: PullRequest.State) -> String {
        switch s {
        case .open: "aberto"
        case .draft: "rascunho"
        case .merged: "mesclado"
        case .closed: "fechado"
        }
    }

    private func checks(_ c: ChecksState) -> String {
        switch c {
        case .passing: " · checks ok"
        case .failing: " · checks falhando"
        case .pending: " · checks rodando"
        default: ""
        }
    }

    private func tone(_ pr: PullRequest) -> Tone {
        if pr.checks == .failing { return .error }
        if pr.state == .merged { return .good }
        return pr.checks == .pending ? .busy : .neutral
    }
}

/// Apresenta a folha pedida pelo modelo.
struct WorkspaceSheetHost: ViewModifier {
    @Environment(AppModel.self) private var model

    func body(content: Content) -> some View {
        content.sheet(item: Binding(get: { model.workspaceSheet }, set: { model.workspaceSheet = $0 })) { sheet in
            switch sheet {
            case .details(let id): SessionDetailsSheet(sessionID: id)
            case .changes(let id, let scope): ChangesView(sessionID: id, scope: scope)
            case .turnDiff(let file): TurnDiffSheet(file: file)
            case .commit(let id): CommitSheet(sessionID: id)
            case .pullRequest(let id): SessionPullRequestSheet(sessionID: id)
            case .newWorktree: NewWorktreeSheet()
            case .newSession: NewSessionSheet()
            case .newProject: NewProjectSheet()
            case .editProject(let project): EditProjectSheet(project: project)
            }
        }
    }
}

private struct TurnDiffSheet: View {
    @Environment(\.dismiss) private var dismiss
    let file: PatchFile

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            HStack {
                Text(file.path).type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Fechar") { dismiss() }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    .keyboardShortcut(.cancelAction)
            }
            GitDiffView(patch: file.patch, path: file.path)
        }
        .padding(Size.space6)
        .frame(minWidth: 580, idealWidth: 760, minHeight: 360, idealHeight: 520)
    }
}
