import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Prévia reduzida de uma imagem, pequena o bastante para ficar no estado salvo da sessão.
enum ImagePreview {
    static let byteLimit = 512 * 1024

    static func make(from data: Data) -> Data? {
        CGImageSourceCreateWithData(data as CFData, nil).flatMap(make)
    }

    static func make(from file: URL) -> Data? {
        CGImageSourceCreateWithURL(file as CFURL, nil).flatMap(make)
    }

    private static func make(from source: CGImageSource) -> Data? {
        for side in [1024, 768, 512, 256] {
            let options = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                           kCGImageSourceThumbnailMaxPixelSize: side] as [CFString: Any]
            guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
            if let data = encode(image), data.count <= byteLimit { return data }
        }
        return nil
    }

    /// PNG preserva a transparência; imagens opacas usam JPEG, bem menor.
    private static func encode(_ image: CGImage) -> Data? {
        let opaque = [.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
        let output = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(output, (opaque ? UTType.jpeg : .png).identifier as CFString, 1, nil) else {
            return nil
        }
        CGImageDestinationAddImage(destination, image, opaque ? [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary : nil)
        return CGImageDestinationFinalize(destination) ? output as Data : nil
    }
}
