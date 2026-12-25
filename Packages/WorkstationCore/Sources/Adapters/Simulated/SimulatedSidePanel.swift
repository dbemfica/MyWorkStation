import Foundation
import CoreGraphics
import ImageIO
import UniformTypeIdentifiers
import Domain
import Application

/// Terminal simulado para testes de interface: ecoa cada linha com um prompt fixo, sem abrir shell.
public struct SimulatedTerminal: TerminalPort {
    public init() {}

    public func start(directory: String, shell: String, columns: Int, rows: Int) async throws -> any TerminalProcess {
        let process = SimulatedTerminalProcess()
        process.emit("Terminal simulado em \(directory)\n$ ")
        return process
    }
}

final class SimulatedTerminalProcess: TerminalProcess, @unchecked Sendable {
    let output: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation

    init() { (output, continuation) = AsyncStream.makeStream(of: String.self) }

    func emit(_ text: String) { continuation.yield(text) }

    func write(_ text: String) async {
        let command = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if command == "exit" { continuation.finish(); return }
        continuation.yield("\(command)\nsaída simulada de \(command)\n$ ")
    }

    func resize(columns: Int, rows: Int) async {}
    func terminate() async { continuation.finish() }
}

/// Imagem sintética (cinza, 64×40) usada pelas capturas simuladas.
enum SyntheticImage {
    static func png() -> Data {
        let width = 64, height = 40
        let space = CGColorSpaceCreateDeviceRGB()
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return Data() }
        context.setFillColor(CGColor(gray: 0.5, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        guard let image = context.makeImage() else { return Data() }
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.png.identifier as CFString, 1, nil) else { return Data() }
        CGImageDestinationAddImage(destination, image, nil)
        CGImageDestinationFinalize(destination)
        return data as Data
    }
}

public struct SimulatedWindowCapture: WindowCapturePort {
    public init() {}

    public func windows() async throws -> [CapturableWindow] {
        [CapturableWindow(id: 1, appName: "Notas", title: "Lista de compras"),
         CapturableWindow(id: 2, appName: "Safari", title: "Documentação")]
    }

    public func capture(_ window: CapturableWindow) async throws -> WindowCapture {
        WindowCapture(png: SyntheticImage.png(), window: window, accessibilityText: "Texto simulado da janela \(window.title)")
    }
}

public struct SimulatedDevices: DevicePort {
    public init() {}

    public func devices() async throws -> [DeviceTarget] {
        [DeviceTarget(id: "SIM-SIMULADO", name: "iPhone simulado", platform: .iOSSimulator, isRunning: true),
         DeviceTarget(id: "emulator-0000", name: "Android simulado", platform: .androidEmulator, isRunning: true)]
    }

    public func screenshot(_ device: DeviceTarget) async throws -> Data { SyntheticImage.png() }
}
