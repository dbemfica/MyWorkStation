import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Domain

/// Copia imagens anexadas para a pasta do app (o caminho continua válido no histórico) e converte
/// HEIC/HEIF e imagens coladas (TIFF) para formatos que os agentes aceitam.
public struct ImageAttachmentStore: Sendable {
    public let folder: URL

    public init(folder: URL) { self.folder = folder }

    public func importImage(at url: URL) throws -> Attachment {
        let ext = url.pathExtension
        guard let type = AttachmentPolicy.imageMediaType(forExtension: ext) else {
            throw NormalizedError(code: "not-image", message: AppText("adapters.lastPathComponentIsntAnImage", "\(url.lastPathComponent) não é uma imagem.", url.lastPathComponent))
        }
        let data = try Data(contentsOf: url)
        if AttachmentPolicy.needsConversion(type) { return try convertToJPEG(data, name: url.lastPathComponent) }
        let target = try destination(ext: ext.lowercased())
        try data.write(to: target)
        return .image(path: target.path, name: url.lastPathComponent, mediaType: type, byteCount: data.count)
    }

    /// Imagem colada (PNG, TIFF…): grava como PNG.
    public func importImageData(_ data: Data, name: String) throws -> Attachment {
        let png = try encode(data, as: .png)
        let target = try destination(ext: "png")
        try png.write(to: target)
        return .image(path: target.path, name: name, mediaType: "image/png", byteCount: png.count)
    }

    public func convertToJPEG(_ data: Data, name: String) throws -> Attachment {
        let jpeg = try encode(data, as: .jpeg)
        let target = try destination(ext: "jpg")
        try jpeg.write(to: target)
        let base = (name as NSString).deletingPathExtension
        return .image(path: target.path, name: base + ".jpg", mediaType: "image/jpeg", byteCount: jpeg.count)
    }

    private func encode(_ data: Data, as type: UTType) throws -> Data {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else {
            throw NormalizedError(code: "image-decode", message: AppText("adapters.couldntReadTheImage", "Não foi possível ler a imagem."))
        }
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, type.identifier as CFString, 1, nil) else {
            throw NormalizedError(code: "image-encode", message: AppText("adapters.couldntConvertTheImage", "Não foi possível converter a imagem."))
        }
        CGImageDestinationAddImage(destination, image, type == .jpeg ? [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary : nil)
        guard CGImageDestinationFinalize(destination) else {
            throw NormalizedError(code: "image-encode", message: AppText("adapters.couldntConvertTheImage", "Não foi possível converter a imagem."))
        }
        return output as Data
    }

    private func destination(ext: String) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("\(UUID().uuidString).\(ext)")
    }
}
