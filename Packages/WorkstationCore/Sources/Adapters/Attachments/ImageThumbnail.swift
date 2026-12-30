import CoreGraphics
import Domain
import Foundation
import ImageIO

/// Origem de uma miniatura. O conteúdo faz parte da identidade: imagem nova na mesma atividade é outra origem.
public enum ImageThumbnailSource: Hashable, Sendable {
    /// Cópia do anexo na pasta do app, que não é reescrita.
    case file(path: String, byteCount: Int)
    case data(Data)
}

/// Bitmap reduzido e já decodificado, na orientação certa e com a transparência do original.
public enum ImageThumbnail {
    /// `width` e `height` são a área em pixels. Com `fills`, a imagem cobre a área; sem, cabe nela. Nunca amplia.
    public static func make(from source: ImageThumbnailSource, width: Int, height: Int, fills: Bool) -> CGImage? {
        guard let image = open(source), let size = pixelSize(of: image) else { return nil }
        let (w, h) = (Double(size.width), Double(size.height))
        let ratios = (Double(width) / w, Double(height) / h)
        let scale = min(1, fills ? max(ratios.0, ratios.1) : min(ratios.0, ratios.1))
        return CGImageSourceCreateThumbnailAtIndex(image, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true, kCGImageSourceThumbnailMaxPixelSize: max(1, Int((max(w, h) * scale).rounded(.up))),
        ] as CFDictionary)
    }

    /// Lê só o cabeçalho, sem decodificar a imagem.
    public static func pixelSize(of source: ImageThumbnailSource) -> PixelSize? { open(source).flatMap(pixelSize) }

    private static var uncached: CFDictionary { [kCGImageSourceShouldCache: false] as CFDictionary }

    private static func open(_ source: ImageThumbnailSource) -> CGImageSource? {
        switch source {
        case .file(let path, _): CGImageSourceCreateWithURL(URL(fileURLWithPath: path) as CFURL, uncached)
        case .data(let data): CGImageSourceCreateWithData(data as CFData, uncached)
        }
    }

    private static func pixelSize(of image: CGImageSource) -> PixelSize? {
        guard let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, uncached) as? [CFString: Any],
              var w = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
              var h = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue, w > 0, h > 0 else { return nil }
        // Orientações 5 a 8 giram 90 graus.
        if let orientation = (properties[kCGImagePropertyOrientation] as? NSNumber)?.intValue, orientation >= 5 { swap(&w, &h) }
        return PixelSize(width: w, height: h)
    }
}
