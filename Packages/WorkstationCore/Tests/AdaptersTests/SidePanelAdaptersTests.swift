import Foundation
import Testing
import Domain
import Application
@testable import Adapters

@Suite("Fase 6: dispositivos e terminal")
struct SidePanelAdaptersTests {
    static let simctlJSON = """
    {"devices":{
      "com.apple.CoreSimulator.SimRuntime.iOS-26-0":[
        {"udid":"SIM-A","name":"iPhone 17","state":"Booted","isAvailable":true},
        {"udid":"SIM-B","name":"iPad Air","state":"Shutdown","isAvailable":true},
        {"udid":"SIM-C","name":"Velho","state":"Shutdown","isAvailable":false}
      ]}}
    """

    static let adbOutput = """
    List of devices attached
    emulator-5554          device product:sdk_gphone64 model:Pixel_9 device:emu64a transport_id:1
    R58M12345              unauthorized usb:1-1 transport_id:2

    """

    @Test("lista simuladores disponíveis, ligados primeiro, e emuladores Android prontos")
    func listsDevices() async throws {
        let runner = RecordingCommandRunner()
        runner.on(["simctl", "list", "devices", "--json"], stdout: Self.simctlJSON)
        runner.on(["devices", "-l"], stdout: Self.adbOutput)
        let devices = LocalDevices(runner: runner, xcrun: "/usr/bin/xcrun", adb: "/sdk/adb", temporaryFolder: FileManager.default.temporaryDirectory)
        let list = try await devices.devices()
        #expect(list.map(\.id) == ["SIM-A", "SIM-B", "emulator-5554"])
        #expect(list[0].isRunning && !list[1].isRunning)
        #expect(list[2] == DeviceTarget(id: "emulator-5554", name: "Pixel 9", platform: .androidEmulator, isRunning: true))
    }

    @Test("sem adb instalado, lista só os simuladores")
    func withoutAdb() async throws {
        let runner = RecordingCommandRunner()
        runner.on(["simctl", "list", "devices", "--json"], stdout: Self.simctlJSON)
        let devices = LocalDevices(runner: runner, xcrun: "/usr/bin/xcrun", adb: nil, temporaryFolder: FileManager.default.temporaryDirectory)
        #expect(try await devices.devices().count == 2)
    }

    @Test("captura do simulador grava num arquivo temporário e lê o PNG")
    func simulatorScreenshot() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-dev-\(UUID().uuidString)")
        let runner = ScreenshotWritingRunner(png: Data([1, 2, 3]))
        let devices = LocalDevices(runner: runner, xcrun: "/usr/bin/xcrun", adb: nil, temporaryFolder: folder)
        let data = try await devices.screenshot(DeviceTarget(id: "SIM-A", name: "iPhone 17", platform: .iOSSimulator, isRunning: true))
        #expect(data == Data([1, 2, 3]))
        #expect(runner.calls.first?.prefix(4) == ["simctl", "io", "SIM-A", "screenshot"])
    }

    @Test("o pseudo-terminal roda o shell no diretório pedido e devolve a saída")
    func ptyRunsShell() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("mw-pty-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let process = try await PseudoTerminal().start(directory: folder.path, shell: "/bin/sh", columns: 80, rows: 24)
        await process.write("echo marca-$((40+2)); pwd; exit\n")
        var output = ""
        for await chunk in process.output { output += chunk }
        #expect(output.contains("marca-42"))
        #expect(output.contains(folder.lastPathComponent))
    }
}

/// Runner que imita o `simctl io … screenshot <arquivo>` gravando bytes sintéticos no caminho pedido.
final class ScreenshotWritingRunner: CommandRunning, @unchecked Sendable {
    let png: Data
    private let lock = NSLock()
    private var _calls: [[String]] = []
    var calls: [[String]] { lock.withLock { _calls } }
    init(png: Data) { self.png = png }

    func run(_ executable: String, _ arguments: [String], workingDirectory: String?, timeout: Double) async throws -> CommandResult {
        lock.withLock { _calls.append(arguments) }
        if let path = arguments.last { try png.write(to: URL(fileURLWithPath: path)) }
        return CommandResult(exitCode: 0, stdout: "", stderr: "")
    }
}
