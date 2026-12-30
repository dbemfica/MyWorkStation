import CoreGraphics
import Domain
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
@testable import Adapters

@Suite("Miniatura no tamanho da tela")
struct ImageThumbnailTests {
    private func png(_ width: Int, _ height: Int, orientation: Int = 1) throws -> Data {
        let context = try #require(CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                             space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 0.5))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, try #require(context.makeImage()), [kCGImagePropertyOrientation: orientation] as CFDictionary)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    private func size(_ image: CGImage?) -> [Int] { image.map { [$0.width, $0.height] } ?? [] }

    @Test("cabe na área ou a cobre, sem ampliar, com orientação e transparência")
    func fitsAndFills() throws {
        let wide = try png(800, 400)
        #expect(size(ImageThumbnail.make(from: .data(wide), width: 100, height: 100, fills: false)) == [100, 50])
        #expect(size(ImageThumbnail.make(from: .data(wide), width: 100, height: 100, fills: true)) == [200, 100])
        #expect(size(ImageThumbnail.make(from: .data(try png(8, 4)), width: 100, height: 100, fills: false)) == [8, 4])
        let rotated = try #require(ImageThumbnail.make(from: .data(try png(800, 400, orientation: 6)), width: 100, height: 100, fills: false))
        #expect(size(rotated) == [50, 100])
        #expect(![.none, .noneSkipFirst, .noneSkipLast].contains(rotated.alphaInfo))
        #expect(ImageThumbnail.make(from: .data(Data("x".utf8)), width: 10, height: 10, fills: false) == nil)
        #expect(ImageThumbnail.make(from: .file(path: "/sintetico/nao-existe.png", byteCount: 1), width: 10, height: 10, fills: false) == nil)
    }

    @Test("medida: importar uma captura de tela colada")
    func measureImport() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let data = try png(3024, 1964)
        let clock = ContinuousClock()
        print("MEDIDA importar 3024x1964:", try clock.measure { _ = try ImageAttachmentStore(folder: folder).importImageData(data, name: "x") })
    }

    @Test("lê as dimensões do cabeçalho, já na orientação certa")
    func readsPixelSize() throws {
        #expect(ImageThumbnail.pixelSize(of: .data(try png(80, 40))) == PixelSize(width: 80, height: 40))
        #expect(ImageThumbnail.pixelSize(of: .data(try png(80, 40, orientation: 6))) == PixelSize(width: 40, height: 80))
        #expect(ImageThumbnail.pixelSize(of: .data(Data("x".utf8))) == nil)
        #expect(ImageThumbnail.pixelSize(of: .file(path: "/sintetico/nao-existe.png", byteCount: 1)) == nil)
    }
}
