import CoreGraphics
import Foundation
import Adapters
import Application
import Domain

/// Imagem da conversa aberta em tamanho maior.
struct ImagePreview: Identifiable {
    enum Source: Hashable, Sendable {
        case local(ImageThumbnailSource)
        case remote(URL)
    }

    static let minimumSheet = CGSize(width: 520, height: 400)
    static let maximumSheet = CGSize(width: 1600, height: 1200)

    let id = UUID()
    let title: UIText
    let source: Source

    /// A modal ocupa quase toda a janela, com uma margem que mostra onde ela está.
    static func sheetSize(in window: CGSize) -> CGSize {
        CGSize(width: min(max(window.width - 120, minimumSheet.width), maximumSheet.width),
               height: min(max(window.height - 120, minimumSheet.height), maximumSheet.height))
    }

    /// Decodifica fora da thread principal, já no tamanho da área em pixels. Não passa pelo cache de miniaturas: a imagem
    /// é grande, e o arquivo pode ter mudado desde a última abertura.
    @concurrent nonisolated static func load(_ source: ImageThumbnailSource, width: Int, height: Int) async -> CGImage? {
        ImageThumbnail.make(from: source, width: width, height: height, fills: false)
    }
}

extension AppModel {
    func openGeneratedFile(_ file: GeneratedFile) {
        guard generatedFiles.locator.exists(file.path) else { return showToast(UIText(.appTheFileNoLongerExists)) }
        imagePreview = ImagePreview(title: .verbatim(file.name), source: .local(.file(path: file.path, byteCount: file.byteCount)))
    }

    /// Prefere o original, como ao copiar: a prévia guardada na sessão é reduzida.
    func openGeneratedImage(_ shown: ActivityItem, in id: SessionID) {
        guard let original = generatedImageSource(shown, in: id) else { return showToast(UIText(.appTheFileNoLongerExists)) }
        let source: ImageThumbnailSource = switch original {
        case .file(let url): .file(path: url.path, byteCount: 0)
        case .image(let data): .data(data)
        }
        imagePreview = ImagePreview(title: shown.input.map(UIText.verbatim) ?? UIText(.conversationGeneratedImage), source: .local(source))
    }

    /// Decide de forma síncrona se o link da conversa é local (tratado pelo app) ou externo (delegado ao sistema).
    func handleConversationLink(_ url: URL, in id: SessionID) -> Bool {
        guard ConversationLink.localPath(for: url) != nil else { return false }
        Task { _ = await openConversationLink(url, in: id) }
        return true
    }

    /// Abre um link clicado numa mensagem: imagens locais vão para a modal interna e outros arquivos locais abrem no sistema.
    @discardableResult
    func openConversationLink(_ url: URL, in id: SessionID) async -> Bool {
        guard let path = ConversationLink.localPath(for: url) else { return false }
        let directory = sessions.session(id)?.workingDirectory
        var resolved: URL?
        for candidate in ConversationLink.candidatePaths(for: path) {
            if let found = await generatedFiles.locator.resolve(candidate, from: directory) {
                resolved = found
                break
            }
        }
        guard let resolved else {
            showToast(UIText(.appTheFileNoLongerExists))
            return true
        }
        if ConversationLink.isPreviewableImage(resolved.path) {
            imagePreview = ImagePreview(title: .verbatim(resolved.lastPathComponent),
                                        source: .local(.file(path: resolved.path, byteCount: 0)))
        } else if !openLocalFile(resolved) {
            showToast(UIText(.appOpenFileFailed))
        }
        return true
    }
}
