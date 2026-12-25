import Foundation
import Observation

/// Leitura e escrita da pasta da sessão, fora da thread principal.
struct FileSource: Sendable {
    enum Contents: Hashable, Sendable {
        case text(String)
        /// Motivo de o arquivo não abrir no visualizador.
        case notice(String)
    }

    /// Itens da pasta já ordenados: pastas primeiro, sem as ocultas.
    var list: @Sendable (URL) async -> [URL]
    var read: @Sendable (String) async -> Contents
    var write: @Sendable (_ text: String, _ path: String) async throws -> Void

    static let local = FileSource(list: { await contents(of: $0) }, read: { await contents(at: $0) },
                                  write: { try await save($0, to: $1) })

    private static let hidden: Set<String> = [".git", ".build", "node_modules", "DerivedData", ".DS_Store"]
    private static let sizeLimit = 1_048_576

    @concurrent private static func contents(of folder: URL) async -> [URL] {
        let items = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey])) ?? []
        return items.filter { !hidden.contains($0.lastPathComponent) }
            .map { (url: $0, key: ($0.hasDirectoryPath ? 0 : 1, $0.lastPathComponent.lowercased())) }
            .sorted { $0.key < $1.key }
            .map(\.url)
    }

    @concurrent private static func contents(at path: String) async -> Contents {
        let url = URL(fileURLWithPath: path)
        guard !url.hasDirectoryPath, let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize else { return .notice("Pasta.") }
        guard size <= sizeLimit else { return .notice("Arquivo grande demais para o visualizador (mais de 1 MB).") }
        guard let data = try? Data(contentsOf: url), let text = String(data: data, encoding: .utf8) else {
            return .notice("Arquivo binário: abra num app próprio.")
        }
        return .text(text)
    }

    @concurrent private static func save(_ text: String, to path: String) async throws {
        try Data(text.utf8).write(to: URL(fileURLWithPath: path), options: .atomic)
    }
}

/// Arquivo aberto no visualizador. Só o último arquivo escolhido aparece, e só depois de lido dá para editar e salvar.
@MainActor
@Observable
final class FileEditorModel {
    private(set) var path: String?
    private(set) var isLoaded = false
    private(set) var notice: String?
    var text = ""
    private var original = ""
    private var isSaving = false
    @ObservationIgnored private var request = 0
    @ObservationIgnored private let source: FileSource

    init(source: FileSource = .local) { self.source = source }

    var canSave: Bool { isLoaded && !isSaving && text != original }

    func open(_ path: String?) async {
        request += 1
        let current = request
        self.path = path
        isLoaded = false
        notice = nil
        guard let path else { return }
        let contents = await source.read(path)
        guard current == request else { return }
        switch contents {
        case .text(let content):
            text = content
            original = content
            isLoaded = true
        case .notice(let message):
            notice = message
        }
    }

    func save() async throws {
        guard canSave, let path else { return }
        let current = request, saved = text
        isSaving = true
        defer { isSaving = false }
        try await source.write(saved, path)
        if current == request { original = saved }
    }
}
