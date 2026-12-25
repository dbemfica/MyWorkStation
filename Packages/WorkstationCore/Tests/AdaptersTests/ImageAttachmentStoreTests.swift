import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Testing
import Domain
@testable import Adapters

/// Imagens sintéticas geradas no teste, numa pasta temporária.
@Suite("Adaptadores: importação de imagens anexadas")
struct ImageAttachmentStoreTests {
    func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("ws-imagens-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func syntheticImage(_ type: UTType) throws -> Data {
        let context = try #require(CGContext(data: nil, width: 4, height: 4, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 4, height: 4))
        let image = try #require(context.makeImage())
        let data = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(data, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return data as Data
    }

    @Test func pngFilesAreCopiedIntoTheAttachmentsFolder() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("print.png")
        try syntheticImage(.png).write(to: source)
        let store = ImageAttachmentStore(folder: dir.appendingPathComponent("anexos"))
        let attachment = try store.importImage(at: source)
        #expect(attachment.kind == .image)
        #expect(attachment.name == "print.png")
        #expect(attachment.mediaType == "image/png")
        let path = try #require(attachment.path)
        #expect(path.hasPrefix(dir.appendingPathComponent("anexos").path))
        #expect(FileManager.default.contents(atPath: path) == FileManager.default.contents(atPath: source.path))
    }

    @Test func tiffFromThePasteboardBecomesPNG() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ImageAttachmentStore(folder: dir)
        let attachment = try store.importImageData(try syntheticImage(.tiff), name: "Imagem colada")
        #expect(attachment.mediaType == "image/png")
        let path = try #require(attachment.path)
        let data = try #require(FileManager.default.contents(atPath: path))
        #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
    }

    @Test func heicStyleConversionProducesJPEG() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        let store = ImageAttachmentStore(folder: dir)
        let attachment = try store.convertToJPEG(try syntheticImage(.png), name: "foto.heic")
        #expect(attachment.mediaType == "image/jpeg")
        #expect(attachment.name == "foto.jpg")
        let path = try #require(attachment.path)
        let data = try #require(FileManager.default.contents(atPath: path))
        #expect(data.starts(with: [0xFF, 0xD8]))
    }

    @Test func undecodableDataIsRejected() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        #expect(throws: NormalizedError.self) { try ImageAttachmentStore(folder: dir).importImageData(Data("não é imagem".utf8), name: "x") }
    }
}
