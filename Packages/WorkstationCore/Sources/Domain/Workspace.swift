import Foundation

// MARK: Anexos

/// Anexo de uma mensagem: imagem (enviada como imagem ao agente) ou texto colado grande.
/// Arquivos comuns entram como `ContextItem.file`, que cada adaptador envia como caminho.
public struct Attachment: Hashable, Sendable, Codable, Identifiable {
    public enum Kind: String, Sendable, Codable { case image, text }
    public var id: UUID
    public var kind: Kind
    public var name: String
    /// Caminho local da imagem (já convertida, quando preciso).
    public var path: String?
    public var mediaType: String?
    public var byteCount: Int
    /// Conteúdo do texto colado.
    public var text: String?
    /// Nome dado pelo app. `name` guarda o texto fonte; sem este campo, o nome veio de fora.
    public private(set) var appName: AppText?

    public init(id: UUID = UUID(), kind: Kind, name: String, path: String?, mediaType: String?, byteCount: Int, text: String?) {
        self.id = id
        self.kind = kind
        self.name = name
        self.path = path
        self.mediaType = mediaType
        self.byteCount = byteCount
        self.text = text
    }

    /// O mesmo anexo com o nome dado pelo app.
    public func named(_ name: AppText) -> Attachment {
        var copy = self
        copy.name = name.source
        copy.appName = name.ownText
        return copy
    }

    public static func image(path: String, name: String, mediaType: String, byteCount: Int) -> Attachment {
        Attachment(kind: .image, name: name, path: path, mediaType: mediaType, byteCount: byteCount, text: nil)
    }

    public static func pastedText(_ text: String) -> Attachment {
        let first = text.split(separator: "\n", omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let short = first.count > 40 ? String(first.prefix(40)) + "…" : first
        return Attachment(kind: .text, name: "", path: nil, mediaType: "text/plain", byteCount: text.utf8.count, text: text)
            .named(AppText("content.pastedText", "Texto colado: \(short)", short))
    }
}

public enum AttachmentRejection: Hashable, Sendable {
    case tooMany, imageTooLarge, unsupportedImage, textTooLarge
    /// O agente da sessão não recebe imagens.
    case imagesUnsupported

    public var message: AppText {
        switch self {
        case .tooMany: AppText("domain.eachMessageAcceptsUpToMaxPerMessage", "Cada mensagem aceita até \(AttachmentPolicy.maxPerMessage) anexos.", AttachmentPolicy.maxPerMessage)
        case .imageTooLarge: AppText("domain.theImageIsLargerThan048", "A imagem passa de \(AttachmentPolicy.maxImageBytes / 1_048_576) MB.", AttachmentPolicy.maxImageBytes / 1_048_576)
        case .unsupportedImage: AppText("domain.unsupportedImageFormatUsePngJpeg", "Formato de imagem não aceito. Use PNG, JPEG, GIF ou WebP.")
        case .textTooLarge: AppText("domain.thePastedTextIsLargerThan", "O texto colado passa de \(AttachmentPolicy.maxTextBytes / 1024) KB.", AttachmentPolicy.maxTextBytes / 1024)
        case .imagesUnsupported: AppText("domain.thisAgentDoesntAcceptImagesSwitch", "Este agente não recebe imagens. Troque de agente ou envie só o texto.")
        }
    }
}

/// Limites e regras dos anexos, iguais para todos os agentes.
public enum AttachmentPolicy {
    public static let maxPerMessage = 10
    /// Limite de imagem da API da Anthropic (o mais restrito dos agentes).
    public static let maxImageBytes = 5 * 1_048_576
    public static let maxTextBytes = 256 * 1024
    /// Colagens acima disto viram anexo de texto em vez de entrar no compositor.
    public static let pasteCharacterThreshold = 4000
    public static let pasteLineThreshold = 80
    public static let sendableImageTypes: Set<String> = ["image/png", "image/jpeg", "image/gif", "image/webp"]

    public static func imageMediaType(forExtension ext: String) -> String? {
        switch ext.lowercased() {
        case "png": "image/png"
        case "jpg", "jpeg": "image/jpeg"
        case "gif": "image/gif"
        case "webp": "image/webp"
        case "heic": "image/heic"
        case "heif": "image/heif"
        default: nil
        }
    }

    /// HEIC/HEIF precisam virar JPEG antes do envio.
    public static func needsConversion(_ mediaType: String) -> Bool {
        mediaType == "image/heic" || mediaType == "image/heif"
    }

    public static func rejection(adding attachment: Attachment, to existing: [Attachment]) -> AttachmentRejection? {
        if existing.count >= maxPerMessage { return .tooMany }
        switch attachment.kind {
        case .image:
            guard let type = attachment.mediaType, sendableImageTypes.contains(type) else { return .unsupportedImage }
            if attachment.byteCount > maxImageBytes { return .imageTooLarge }
        case .text:
            if attachment.byteCount > maxTextBytes { return .textTooLarge }
        }
        return nil
    }

    public static func shouldAttachPaste(_ text: String) -> Bool {
        if text.count > pasteCharacterThreshold { return true }
        return text.reduce(0) { $1 == "\n" ? $0 + 1 : $0 } >= pasteLineThreshold
    }

    /// Acrescenta os textos colados à mensagem; imagens vão pelo canal de imagem do adaptador.
    public static func render(_ attachments: [Attachment], into text: String) -> String {
        var text = text
        for item in attachments where item.kind == .text {
            text += "\n\nTexto colado pelo usuário (\(item.name)):\n```\n\(item.text ?? "")\n```"
        }
        return text
    }
}

extension Message {
    /// Anexos enviados com a mensagem (mensagens antigas não têm o campo).
    public var attachmentList: [Attachment] {
        get { attachments ?? [] }
        set { attachments = newValue.isEmpty ? nil : newValue }
    }
}

// MARK: Pontos de restauração e worktree

/// Estado dos arquivos antes (e depois) de um turno, gravado como commit numa referência privada do Git.
public struct FileCheckpoint: Hashable, Sendable, Codable, Identifiable {
    public var id: UUID
    /// Mensagem do usuário que abriu o turno.
    public var messageID: UUID
    public var directory: String
    public var before: String
    public var after: String?
    public var createdAt: Date

    public init(id: UUID = UUID(), messageID: UUID, directory: String, before: String, after: String? = nil, createdAt: Date = Date()) {
        self.id = id
        self.messageID = messageID
        self.directory = directory
        self.before = before
        self.after = after
        self.createdAt = createdAt
    }
}

/// Worktree criado pelo app para a sessão.
public struct SessionWorktree: Hashable, Sendable, Codable {
    public var path: String
    public var branch: String
    public var repositoryRoot: String
    public init(path: String, branch: String, repositoryRoot: String) {
        self.path = path
        self.branch = branch
        self.repositoryRoot = repositoryRoot
    }
}

/// Pull request aberto a partir da sessão, com o último estado lido.
public struct LinkedPullRequest: Hashable, Sendable, Codable {
    public var connector: ConnectorID
    public var pullRequest: PullRequest
    public var updatedAt: Date
    public init(connector: ConnectorID, pullRequest: PullRequest, updatedAt: Date = Date()) {
        self.connector = connector
        self.pullRequest = pullRequest
        self.updatedAt = updatedAt
    }
}

extension AgentSession {
    public static let checkpointLimit = 200

    public mutating func recordCheckpoint(_ checkpoint: FileCheckpoint) {
        fileCheckpoints.removeAll { $0.messageID == checkpoint.messageID }
        fileCheckpoints.append(checkpoint)
        if fileCheckpoints.count > Self.checkpointLimit {
            fileCheckpoints.removeFirst(fileCheckpoints.count - Self.checkpointLimit)
        }
    }

    public mutating func completeCheckpoint(messageID: UUID, after: String) {
        guard let index = fileCheckpoints.lastIndex(where: { $0.messageID == messageID }) else { return }
        fileCheckpoints[index].after = after
    }

    public func fileCheckpoint(for messageID: UUID) -> FileCheckpoint? {
        fileCheckpoints.last { $0.messageID == messageID }
    }

    /// Primeiro ponto da sessão na pasta atual: base de "mudanças da sessão".
    public var sessionBaseCheckpoint: FileCheckpoint? {
        guard let workingDirectory else { return nil }
        return fileCheckpoints.first { $0.directory == workingDirectory }
    }
}

extension ContextItem {
    /// Comentário numa linha do diff, enviado como citação com arquivo e linha.
    public static func lineComment(path: String, line: Int, code: String, comment: String) -> ContextItem {
        let location = "\(path):\(line)"
        return ContextItem(kind: .quote, source: nil, title: "Citação: \(location)", externalID: nil,
                           scope: "\(location)\n\(code)", comment: comment.isEmpty ? nil : comment)
    }
}

// MARK: Diff por arquivo

/// Um arquivo de um patch com vários arquivos (`git diff`).
public struct PatchFile: Hashable, Sendable, Identifiable {
    public enum Status: String, Sendable { case added, deleted, modified, renamed }
    public var path: String
    public var oldPath: String?
    public var status: Status
    public var isBinary: Bool
    public var additions: Int
    public var deletions: Int
    public var patch: String
    public var id: String { path }

    public static func split(_ patch: String) -> [PatchFile] {
        var files: [PatchFile] = []
        var current: PatchFile?
        var start = patch.startIndex
        var end = patch.startIndex
        var inHunk = false
        // As linhas de um arquivo são contíguas: o trecho dele sai do original de uma vez, sem juntar linha a linha.
        func flush() {
            guard var file = current else { return }
            file.patch = String(patch[start..<end])
            files.append(file)
        }
        for line in patch.split(separator: "\n", omittingEmptySubsequences: false) {
            if line.hasPrefix("diff --git ") {
                flush()
                inHunk = false
                start = line.startIndex
                end = line.endIndex
                current = PatchFile(path: Self.pathFromHeader(line), oldPath: nil, status: .modified, isBinary: false,
                                    additions: 0, deletions: 0, patch: "")
                continue
            }
            guard current != nil else { continue }
            end = line.endIndex
            if line.hasPrefix("@@") {
                inHunk = true
            } else if inHunk {
                if line.hasPrefix("+") { current?.additions += 1 } else if line.hasPrefix("-") { current?.deletions += 1 }
            } else if line.hasPrefix("new file mode") {
                current?.status = .added
            } else if line.hasPrefix("deleted file mode") {
                current?.status = .deleted
            } else if line.hasPrefix("rename from ") {
                current?.oldPath = String(line.dropFirst("rename from ".count))
                current?.status = .renamed
            } else if line.hasPrefix("rename to ") {
                current?.path = String(line.dropFirst("rename to ".count))
            } else if line.hasPrefix("+++ b/") {
                current?.path = String(line.dropFirst(6))
            } else if line.hasPrefix("--- a/"), current?.status == .deleted {
                current?.path = String(line.dropFirst(6))
            } else if line.hasPrefix("Binary files ") || line == "GIT binary patch" {
                current?.isBinary = true
            }
        }
        flush()
        return files
    }

    /// Junta os diffs em até `limit` bytes. Quando não cabem todos, os que sobram ficam só com o cabeçalho:
    /// o arquivo continua listado, sem as linhas alteradas.
    public static func joined(_ files: [PatchFile], limit: Int) -> String {
        let headers = files.map(\.header)
        var room = limit
        var listed = 0
        for header in headers {
            guard header.utf8.count + 1 <= room else { break }
            room -= header.utf8.count + 1
            listed += 1
        }
        return (0..<listed).map { index in
            let extra = files[index].patch.utf8.count - headers[index].utf8.count
            guard extra <= room else { return headers[index] }
            room -= extra
            return files[index].patch
        }.joined(separator: "\n")
    }

    /// Tudo o que vem antes das linhas alteradas.
    private var header: String {
        let marks = ["\n@@", "\nGIT binary patch"].compactMap { patch.range(of: $0)?.lowerBound }
        return marks.min().map { String(patch[..<$0]) } ?? patch
    }

    /// Retira os arquivos de `reported`. Os caminhos do diff partem de `root`; os informados são completos ou partem de `directory`.
    public static func excluding(_ reported: Set<String>, from files: [PatchFile], root: String, directory: String) -> [PatchFile] {
        guard !reported.isEmpty else { return files }
        func full(_ path: String, _ base: String) -> String {
            URL(fileURLWithPath: path.hasPrefix("/") ? path : base + "/" + path).resolvingSymlinksInPath().path
        }
        let known = Set(reported.map { full($0, directory) })
        return files.filter { !known.contains(full($0.path, root)) }
    }

    /// `diff --git a/X b/X`: com o mesmo nome dos dois lados, divide ao meio (nomes com espaço).
    private static func pathFromHeader(_ line: Substring) -> String {
        let rest = line.dropFirst("diff --git ".count)
        let half = (rest.count - 1) / 2
        if rest.count % 2 == 1 {
            let left = rest.prefix(half), right = rest.suffix(half)
            if left.hasPrefix("a/"), right.hasPrefix("b/"), left.dropFirst(2) == right.dropFirst(2) {
                return String(right.dropFirst(2))
            }
        }
        if let range = rest.range(of: " b/", options: .backwards) { return String(rest[range.upperBound...]) }
        return String(rest)
    }
}
