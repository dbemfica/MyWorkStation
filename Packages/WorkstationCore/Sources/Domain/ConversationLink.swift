import Foundation

/// Interpretação dos links clicados em mensagens da conversa.
public enum ConversationLink {
    /// Esquema interno usado para dar um URL válido a links locais relativos no `Text` do SwiftUI.
    private static let relativeScheme = "workstation-local"
    /// Formatos raster suportados pela ampliação (`CGImageSource`), além dos aceitos nos anexos.
    private static let extraPreviewableImageExtensions: Set<String> = ["tif", "tiff", "bmp"]

    /// Caminho local representado pelo link, ou `nil` quando o link é externo ou só uma âncora.
    public static func localPath(for url: URL) -> String? {
        if let scheme = url.scheme?.lowercased() {
            if scheme == relativeScheme {
                guard let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
                      let path = components.queryItems?.first(where: { $0.name == "path" })?.value,
                      !path.isEmpty else { return nil }
                return path
            }
            guard scheme == "file" else { return nil }
            if let host = url.host(percentEncoded: false), !host.isEmpty, host.lowercased() != "localhost" { return nil }
        } else {
            // `//host/caminho` é relativo ao esquema, não um arquivo local.
            if let host = url.host(percentEncoded: false), !host.isEmpty { return nil }
        }
        let path = url.path(percentEncoded: false)
        guard !path.isEmpty else { return nil }
        return path
    }

    /// Garante esquema em links locais sem esquema (`/caminho`, `~/caminho`, `relativo`), para o `Text` do macOS tratá-los como clicáveis.
    public static func clickableURL(for url: URL) -> URL {
        guard url.scheme == nil, let path = localPath(for: url) else { return url }
        if path.hasPrefix("/") { return URL(fileURLWithPath: path) }
        var components = URLComponents()
        components.scheme = relativeScheme
        components.queryItems = [URLQueryItem(name: "path", value: path)]
        return components.url ?? url
    }

    /// Caminhos candidatos para resolver um link local, incluindo a forma sem `:linha` ou `:linha:coluna`.
    public static func candidatePaths(for path: String) -> [String] {
        guard let suffix = path.range(of: #":\d+(?::\d+)?$"#, options: .regularExpression) else { return [path] }
        let stripped = String(path[..<suffix.lowerBound])
        return stripped.isEmpty ? [path] : [path, stripped]
    }

    /// Imagens que a modal interna consegue exibir.
    public static func isPreviewableImage(_ path: String) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        return AttachmentPolicy.imageMediaType(forExtension: ext) != nil || extraPreviewableImageExtensions.contains(ext)
    }
}
