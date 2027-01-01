import Foundation
import Domain
import Application

/// Documentos gerados em cada turno. Procura no disco uma vez por turno e guarda o resultado até um limite de memória.
@MainActor
final class GeneratedFilesStore {
    struct Key: Hashable {
        let session: SessionID
        let turn: String
        /// Ponto de restauração final. Ele fecha depois do turno e traz os arquivos do diff.
        let checkpoint: String?
    }

    let locator: any GeneratedFileLocating
    private var entries = CostLimitedCache<Key, [GeneratedFile]>(limit: 500_000)
    /// Buscas feitas de fato; usado pelos testes.
    private(set) var searches = 0

    init(locator: any GeneratedFileLocating) { self.locator = locator }

    func known(_ key: Key) -> [GeneratedFile]? { entries.value(for: key) }

    func locate(_ search: GeneratedFileSearch, for key: Key) async -> [GeneratedFile] {
        searches += 1
        let files = await locator.locate(search)
        entries.store(files, for: key, cost: files.reduce(200) { $0 + $1.path.utf8.count + 100 })
        return files
    }
}

extension AppModel {
    func generatedFilesKey(_ turn: ConversationTurn, in id: SessionID) -> GeneratedFilesStore.Key? {
        guard turn.status != .working else { return nil }
        let checkpoint = turn.promptID.flatMap { sessions.projection(id)?.thread.checkpoint(for: $0) }
        return .init(session: id, turn: turn.id, checkpoint: checkpoint?.after)
    }

    /// Lê a sessão inteira: chame numa tarefa, nunca no `body`.
    func generatedFiles(_ turn: ConversationTurn, key: GeneratedFilesStore.Key) async -> [GeneratedFile] {
        if let known = generatedFiles.known(key) { return known }
        guard let session = sessions.session(key.session) else { return [] }
        let prompt = turn.promptID.flatMap { id in session.messages.first { $0.id == id } }
        let run = prompt?.runID ?? turn.messages.first?.runID
        // Uma orientação no meio do turno separa as respostas em blocos; todas são do mesmo resultado.
        let ids = Set(turn.messages.map(\.id))
        let texts = session.messages.filter { $0.role == .agent && (ids.contains($0.id) || (run != nil && $0.runID == run)) }.map(\.text)
        let activities = session.activities.filter { run != nil && $0.runID == run }
        let patches = activities.filter { $0.kind == .fileChange }.map(\.output)
        // Imagens que já aparecem na conversa como geradas.
        let shown = Set(activities.filter { $0.previewImage != nil }.compactMap(Self.savedImagePath))
        let checkpoint = prompt.flatMap { session.fileCheckpoint(for: $0.id) }

        var files: [PatchFile] = []
        if let prompt, checkpoint?.after != nil {
            files = (try? await workspace.changes(key.session, .turn(prompt.id))) ?? []
        }
        let search = await Self.search(texts: texts, files: files, patches: patches, shown: shown,
                                       directory: checkpoint?.directory ?? session.workingDirectory,
                                       startedAt: prompt?.turnTiming?.startedAt)
        guard !Task.isCancelled else { return [] }
        let found = await generatedFiles.locate(search, for: key)
        return found
    }

    @concurrent private nonisolated static func search(texts: [String], files: [PatchFile], patches: [String], shown: Set<String>,
                                                       directory: String?, startedAt: Date?) async -> GeneratedFileSearch {
        let files = files.isEmpty ? patches.flatMap(PatchFile.split) : files
        return GeneratedFileSearch(directory: directory,
                                   changed: GeneratedFiles.changedPaths(in: files).filter { !shown.contains($0) },
                                   mentioned: texts.flatMap(GeneratedFiles.mentionedPaths).filter { !shown.contains($0) },
                                   startedAt: startedAt)
    }

    /// O Codex informa na saída da ação onde salvou a imagem.
    private nonisolated static func savedImagePath(_ item: ActivityItem) -> String? {
        guard item.kind == .imageGeneration, item.output.hasPrefix("/"),
              AttachmentPolicy.imageMediaType(forExtension: (item.output as NSString).pathExtension) != nil else { return nil }
        return item.output
    }

    func copyGeneratedFile(_ file: GeneratedFile) { copyFile(URL(fileURLWithPath: file.path)) }

    private func copyFile(_ url: URL?) {
        guard let url, generatedFiles.locator.exists(url.path) else { return showToast(UIText(.appTheFileNoLongerExists)) }
        showToast(conversationActions.copyFile(url))
    }

    /// Arquivo da lista de alterações, com o caminho relativo à raiz do repositório.
    func copyTurnFile(_ path: String, prompt: UUID?, in id: SessionID) async {
        let session = sessions.session(id)
        let directory = prompt.flatMap { session?.fileCheckpoint(for: $0)?.directory } ?? session?.workingDirectory
        copyFile(await generatedFiles.locator.resolve(path, from: directory))
    }

    func copyGeneratedImage(_ shown: ActivityItem, in id: SessionID) {
        guard let source = generatedImageSource(shown, in: id) else { return showToast(UIText(.appTheFileNoLongerExists)) }
        showToast(conversationActions.copyImage(source))
    }

    /// Prefere o arquivo original: a prévia guardada na sessão é reduzida. O bloco do turno não carrega a saída da ação,
    /// por isso ela é lida da sessão.
    func generatedImageSource(_ shown: ActivityItem, in id: SessionID) -> CopiedItem? {
        let item = sessions.currentSession(id)?.activities.last { $0.id == shown.id } ?? shown
        if let path = Self.savedImagePath(item), generatedFiles.locator.exists(path) {
            return .file(URL(fileURLWithPath: path))
        }
        return item.previewImage.map(CopiedItem.image)
    }
}
