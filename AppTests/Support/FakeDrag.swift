import AppKit

/// Arraste simulado, com área de transferência própria: a do Mac e o mouse não são usados.
@MainActor
final class FakeDrag: NSObject, @MainActor NSDraggingInfo {
    let draggingPasteboard = NSPasteboard(name: NSPasteboard.Name("arraste-\(UUID().uuidString)"))
    var draggingLocation = NSPoint.zero

    init(files: [URL]) {
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.writeObjects(files as [NSURL])
    }

    init(png: Data) {
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.setData(png, forType: .png)
    }

    init(text: String) {
        super.init()
        draggingPasteboard.clearContents()
        draggingPasteboard.setString(text, forType: .string)
    }

    func release() { draggingPasteboard.releaseGlobally() }

    var draggingDestinationWindow: NSWindow? { nil }
    var draggingSourceOperationMask: NSDragOperation { [.copy, .generic, .link] }
    var draggedImageLocation: NSPoint { draggingLocation }
    var draggedImage: NSImage? { nil }
    var draggingSource: Any? { nil }
    var draggingSequenceNumber: Int { 1 }
    var draggingFormation: NSDraggingFormation = .default
    var animatesToDestination = false
    var numberOfValidItemsForDrop = 0
    var springLoadingHighlight: NSSpringLoadingHighlight { .none }
    func slideDraggedImage(to screenPoint: NSPoint) {}
    func resetSpringLoading() {}
    func enumerateDraggingItems(options: NSDraggingItemEnumerationOptions, for view: NSView?, classes: [AnyClass],
                                searchOptions: [NSPasteboard.ReadingOptionKey: Any],
                                using block: (NSDraggingItem, Int, UnsafeMutablePointer<ObjCBool>) -> Void) {}
}

/// Arquivos sintéticos de um teste, apagados por quem os criou.
enum DroppedSamples {
    @MainActor static var png: Data {
        let image = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: 4, pixelsHigh: 4, bitsPerSample: 8, samplesPerPixel: 4,
                                     hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        return image.representation(using: .png, properties: [:])!
    }

    @MainActor static func write(_ names: [String]) throws -> (folder: URL, files: [URL]) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-arraste-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let files = try names.map { name in
            let url = folder.appendingPathComponent(name)
            try (url.pathExtension == "png" ? png : Data("sintético".utf8)).write(to: url)
            return url
        }
        return (folder, files)
    }
}
