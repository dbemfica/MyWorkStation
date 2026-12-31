// Explícito por causa do `CGSize`: sem ele, o compilador cai na otimização do build Release.
import CoreGraphics
import Foundation

/// Dimensões de uma imagem em pixels, já na orientação em que ela aparece.
public struct PixelSize: Hashable, Sendable {
    public let width: Int
    public let height: Int

    public init(width: Int, height: Int) {
        self.width = width
        self.height = height
    }

    /// Tamanho exibido: cabe na área, mantém a proporção e nunca amplia.
    public func fitted(in box: CGSize) -> CGSize {
        let size = CGSize(width: Double(max(1, width)), height: Double(max(1, height)))
        let scale = min(1, box.width / size.width, box.height / size.height)
        return CGSize(width: size.width * scale, height: size.height * scale)
    }
}

/// Documento ou mídia que o agente gerou num turno, já localizado no disco.
public struct GeneratedFile: Hashable, Sendable, Identifiable {
    public let path: String
    public let byteCount: Int
    /// Só em imagens cujo cabeçalho pôde ser lido.
    public let pixelSize: PixelSize?
    public var id: String { path }
    public var name: String { (path as NSString).lastPathComponent }
    public var fileExtension: String { (path as NSString).pathExtension.lowercased() }
    public var isImage: Bool { AttachmentPolicy.imageMediaType(forExtension: fileExtension) != nil }

    public init(path: String, byteCount: Int, pixelSize: PixelSize? = nil) {
        self.path = path
        self.byteCount = byteCount
        self.pixelSize = pixelSize
    }
}

/// Regras para achar, no resultado de um turno, os arquivos que o usuário pode querer reaproveitar.
public enum GeneratedFiles {
    /// Cartões por turno.
    public static let limit = 20
    /// Caminhos do texto que chegam a ser procurados no disco.
    public static let candidateLimit = 100

    /// Código e texto comum ficam de fora: num turno de programação, encheriam a conversa.
    private static let documentExtensions: Set<String> = [
        "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "tif", "tiff", "bmp", "svg",
        "pdf", "doc", "docx", "xls", "xlsx", "xlsm", "ppt", "pptx", "pages", "numbers", "key",
        "csv", "tsv", "rtf", "odt", "ods", "odp", "epub",
        "mp3", "wav", "m4a", "aac", "flac", "ogg", "aiff", "mp4", "mov", "m4v", "webm", "zip",
    ]

    public static func isDocument(_ path: String) -> Bool {
        documentExtensions.contains((path as NSString).pathExtension.lowercased())
    }

    /// Documentos do diff do turno, sem os excluídos.
    public static func changedPaths(in files: [PatchFile]) -> [String] {
        files.filter { $0.status != .deleted && isDocument($0.path) }.map(\.path)
    }

    /// Documentos citados na resposta, na ordem do texto. Um nome com espaço só é reconhecido em link, crase, aspas ou
    /// negrito. São candidatos: quem chama confere no disco quais existem.
    public static func mentionedPaths(in text: String) -> [String] {
        let whole = NSRange(text.startIndex..., in: text)
        var found: [(location: Int, path: String)] = []
        for (pattern, isLink) in patterns {
            for match in pattern.matches(in: text, range: whole) {
                guard let range = Range(match.range(at: 1), in: text),
                      let path = path(from: String(text[range]), isLink: isLink) else { continue }
                found.append((match.range(at: 1).location, path))
            }
        }
        var seen: Set<String> = []
        return Array(found.sorted { $0.location < $1.location }.map(\.path).filter { seen.insert($0).inserted }.prefix(candidateLimit))
    }

    private static let patterns: [(NSRegularExpression, isLink: Bool)] = [
        (#"\]\(<([^>\n]+)>"#, true),
        (#"\]\(((?:[^()<>\n]|\([^()\n]*\))+)\)"#, true),
        (#"`([^`\n]+)`"#, false),
        (#""([^"\n]+)""#, false),
        (#"“([^”\n]+)”"#, false),
        (#"\*\*([^*\n]+)\*\*"#, false),
        (#"([^\s`"“”'<>()\[\]*|]+)"#, false),
    ].map { (try! NSRegularExpression(pattern: $0.0), $0.1) }

    private static func path(from raw: String, isLink: Bool) -> String? {
        var text = raw.trimmingCharacters(in: .whitespaces)
        // `[nome](caminho "título")`
        if isLink, let title = text.range(of: #"\s+"[^"]*"$"#, options: .regularExpression) { text.removeSubrange(title) }
        while let last = text.last, ".,;:!?".contains(last) { text.removeLast() }
        if text.lowercased().hasPrefix("file://") {
            guard let url = URL(string: text) ?? URL(string: text.replacingOccurrences(of: " ", with: "%20")) else { return nil }
            text = url.path
        } else if text.range(of: #"^[A-Za-z][A-Za-z0-9+.-]*:"#, options: .regularExpression) != nil {
            return nil
        } else if isLink {
            text = text.removingPercentEncoding ?? text
        }
        return isDocument(text) ? text : nil
    }
}
