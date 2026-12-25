import Foundation
import Domain
import Application

/// Shell simulado: o teste emite a saída e lê o que foi digitado.
public final class FakeTerminalProcess: TerminalProcess, @unchecked Sendable {
    public let output: AsyncStream<String>
    private let continuation: AsyncStream<String>.Continuation
    private let lock = NSLock()
    private var _written: [String] = []
    private var _terminated = false

    public init() {
        (output, continuation) = AsyncStream.makeStream(of: String.self)
    }

    public var written: [String] { lock.withLock { _written } }
    public var terminated: Bool { lock.withLock { _terminated } }

    public func emit(_ text: String) { continuation.yield(text) }
    public func finish() { continuation.finish() }

    public func write(_ text: String) async { lock.withLock { _written.append(text) } }
    public func resize(columns: Int, rows: Int) async {}
    public func terminate() async {
        lock.withLock { _terminated = true }
        continuation.finish()
    }
}

public final class FakeTerminalPort: TerminalPort, @unchecked Sendable {
    public struct Start: Sendable { public var directory: String; public var shell: String }
    private let lock = NSLock()
    private var _started: [Start] = []
    private var _processes: [FakeTerminalProcess] = []
    public var failure: NormalizedError?

    public init() {}

    public var started: [Start] { lock.withLock { _started } }
    public var last: FakeTerminalProcess? { lock.withLock { _processes.last } }

    public func start(directory: String, shell: String, columns: Int, rows: Int) async throws -> any TerminalProcess {
        if let failure { throw failure }
        let process = FakeTerminalProcess()
        lock.withLock {
            _started.append(Start(directory: directory, shell: shell))
            _processes.append(process)
        }
        return process
    }
}

/// Uma janela sintética com texto de acessibilidade.
public final class FakeWindowCapture: WindowCapturePort, @unchecked Sendable {
    public var failure: NormalizedError?
    public var list = [CapturableWindow(id: 7, appName: "Notas", title: "Lista")]

    public init() {}

    public func windows() async throws -> [CapturableWindow] { list }

    public func capture(_ window: CapturableWindow) async throws -> WindowCapture {
        if let failure { throw failure }
        return WindowCapture(png: Data([0x89, 0x50, 0x4E, 0x47]), window: window, accessibilityText: "Comprar pão\nPagar contas")
    }
}

/// Um simulador iOS e um emulador Android sintéticos.
public final class FakeDevices: DevicePort, @unchecked Sendable {
    private let lock = NSLock()
    private var _screenshots: [String] = []
    public var list = [
        DeviceTarget(id: "SIM-1", name: "iPhone 17", platform: .iOSSimulator, isRunning: true),
        DeviceTarget(id: "emulator-5554", name: "Pixel 9", platform: .androidEmulator, isRunning: true),
    ]

    public init() {}

    public var screenshots: [String] { lock.withLock { _screenshots } }

    public func devices() async throws -> [DeviceTarget] { list }

    public func screenshot(_ device: DeviceTarget) async throws -> Data {
        lock.withLock { _screenshots.append(device.id) }
        return Data([0x89, 0x50, 0x4E, 0x47])
    }
}
