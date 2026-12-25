import CoreGraphics
import Foundation
import ImageIO
import Testing
import UniformTypeIdentifiers
import Domain
import Application
@testable import Adapters

@Suite("Codex: geração de imagem")
struct CodexImageGenerationTests {
    /// PNG sintético de ruído: não comprime, então passa do limite da prévia como as imagens geradas de verdade.
    static func png(width: Int, height: Int, alpha: Bool = false) throws -> Data {
        var pixels = Data(count: width * height * 4)
        pixels.withUnsafeMutableBytes { arc4random_buf($0.baseAddress!, $0.count) }
        let info = alpha ? CGImageAlphaInfo.last : .noneSkipLast
        let provider = try #require(CGDataProvider(data: pixels as CFData))
        let image = try #require(CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: width * 4,
                                         space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGBitmapInfo(rawValue: info.rawValue),
                                         provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent))
        let output = NSMutableData()
        let destination = try #require(CGImageDestinationCreateWithData(output, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        #expect(CGImageDestinationFinalize(destination))
        return output as Data
    }

    static func size(_ data: Data) -> CGSize? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateImageAtIndex(source, 0, nil) else { return nil }
        return CGSize(width: image.width, height: image.height)
    }

    func finished(_ item: JSONValue) throws -> ActivityItem {
        var activity = try #require(CodexMapping.activity(item, runID: RunID("U1")))
        activity.apply(CodexMapping.completion(item, activity: activity))
        return activity
    }

    @Test func largeGeneratedImageBecomesActivityWithReducedPreview() throws {
        let original = try Self.png(width: 1536, height: 1024)
        #expect(original.count > 512 * 1024)
        let activity = try finished([
            "id": "I1", "type": "imageGeneration", "status": "completed", "revisedPrompt": "Uma caneta azul", "failure": nil,
            "result": .string(original.base64EncodedString()), "savedPath": "/tmp/projeto-sintetico/I1.png"
        ])
        #expect(activity.title == "Gerador de imagens")
        #expect(activity.input == "Uma caneta azul")
        #expect(activity.output == "/tmp/projeto-sintetico/I1.png")
        #expect(activity.state == .completed)
        let preview = try #require(activity.previewImage)
        #expect(preview.count <= 512 * 1024)
        let size = try #require(Self.size(preview))
        #expect(abs(size.width / size.height - 1.5) < 0.01)
    }

    @Test func transparentPreviewAlsoRespectsTheLimit() throws {
        let original = try Self.png(width: 1024, height: 1024, alpha: true)
        let activity = try finished(["id": "I1", "type": "imageGeneration", "status": "completed",
                                     "result": .string(original.base64EncodedString())])
        let preview = try #require(activity.previewImage)
        #expect(preview.count <= 512 * 1024)
    }

    @Test func readsSavedFileWhenTheImageIsNotInline() throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("imagem-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        try Self.png(width: 8, height: 4).write(to: file)
        let activity = try finished(["id": "I1", "type": "imageGeneration", "status": "completed", "result": "",
                                     "fileId": "arquivo-sintetico", "savedPath": .string(file.path)])
        #expect(activity.previewImage.flatMap(Self.size) == CGSize(width: 8, height: 4))
    }

    @Test func usageLimitFailureIsReported() throws {
        let activity = try finished(["id": "I1", "type": "imageGeneration", "status": "completed", "result": "",
                                     "failure": ["type": "usageLimitExceeded", "limitId": "imagens", "resetsAt": nil]])
        #expect(activity.state == .failed)
        #expect(activity.output == "Limite de uso da geração de imagens atingido.")
        #expect(activity.previewImage == nil)
    }

    /// Uma atualização sem início seria descartada pela sessão, e a imagem sumiria.
    @Test func completionWithoutStartStillOpensTheActivity() async throws {
        let h = CodexConnectorTests.Harness()
        h.transport.on("thread/start", result: ["thread": ["id": "T1"]])
        let image = try Self.png(width: 8, height: 4).base64EncodedString()
        let events = try await CodexActivityTests().run(h, notifications: [
            ["method": "item/completed", "params": ["threadId": "T1", "turnId": "U1", "item": [
                "id": "I1", "type": "imageGeneration", "status": "completed", "result": .string(image)]]],
            ["method": "turn/completed", "params": ["threadId": "T1", "turn": ["id": "U1", "status": "completed", "items": []]]]
        ])
        let started = events.firstIndex { if case .activityStarted(let a) = $0 { a.id == "I1" } else { false } }
        let completed = events.firstIndex { if case .activityCompleted(let u) = $0 { u.id == "I1" && u.previewImage != nil } else { false } }
        #expect(try #require(started) < #require(completed))
    }
}
