import Foundation
import Domain
import Application

/// Simuladores iOS por `xcrun simctl` e emuladores Android por `adb`, sem chaves nem contas.
public struct LocalDevices: DevicePort {
    let runner: any CommandRunning
    let xcrun: String
    let adb: String?
    let temporaryFolder: URL

    public init(runner: any CommandRunning = ProcessRunner(), xcrun: String = "/usr/bin/xcrun",
                adb: String? = LocalDevices.findAdb(), temporaryFolder: URL = FileManager.default.temporaryDirectory) {
        self.runner = runner
        self.xcrun = xcrun
        self.adb = adb
        self.temporaryFolder = temporaryFolder
    }

    /// `adb` do SDK do Android Studio ou de `ANDROID_HOME`.
    public static func findAdb(environment: [String: String] = ProcessInfo.processInfo.environment) -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let candidates = [environment["ANDROID_HOME"], environment["ANDROID_SDK_ROOT"], "\(home)/Library/Android/sdk"]
            .compactMap { $0 }.map { "\($0)/platform-tools/adb" } + ["/opt/homebrew/bin/adb", "/usr/local/bin/adb"]
        return candidates.first { FileManager.default.isExecutableFile(atPath: $0) }
    }

    public func devices() async throws -> [DeviceTarget] {
        var result: [DeviceTarget] = []
        if let simulators = try? await runner.run(xcrun, ["simctl", "list", "devices", "--json"], workingDirectory: nil, timeout: 15),
           simulators.exitCode == 0 {
            result += Self.parseSimulators(simulators.stdout)
        }
        if let adb, let android = try? await runner.run(adb, ["devices", "-l"], workingDirectory: nil, timeout: 10),
           android.exitCode == 0 {
            result += Self.parseAdb(android.stdout)
        }
        return result
    }

    public func screenshot(_ device: DeviceTarget) async throws -> Data {
        try FileManager.default.createDirectory(at: temporaryFolder, withIntermediateDirectories: true)
        let file = temporaryFolder.appendingPathComponent("tela-\(UUID().uuidString).png")
        defer { try? FileManager.default.removeItem(at: file) }
        switch device.platform {
        case .iOSSimulator:
            let r = try await runner.run(xcrun, ["simctl", "io", device.id, "screenshot", file.path], workingDirectory: nil, timeout: 20)
            guard r.exitCode == 0 else { throw failure(device, r.stderr) }
        case .androidEmulator:
            guard let adb else { throw NormalizedError(code: "adb-missing", message: AppText("adapters.adbNotFound", "adb não encontrado."), recovery: AppText("adapters.installAndroidSdkPlatformTools", "Instale o Android SDK Platform Tools.")) }
            let remote = "/data/local/tmp/mw-tela.png"
            let shot = try await runner.run(adb, ["-s", device.id, "shell", "screencap", "-p", remote], workingDirectory: nil, timeout: 20)
            guard shot.exitCode == 0 else { throw failure(device, shot.stderr) }
            let pull = try await runner.run(adb, ["-s", device.id, "pull", remote, file.path], workingDirectory: nil, timeout: 20)
            guard pull.exitCode == 0 else { throw failure(device, pull.stderr) }
        }
        return try Data(contentsOf: file)
    }

    private func failure(_ device: DeviceTarget, _ stderr: String) -> NormalizedError {
        NormalizedError(code: "device-screenshot", message: AppText("adapters.couldntCaptureTheScreenOfName", "Não foi possível capturar a tela de \(device.name).", device.name),
                        recovery: device.isRunning ? .diagnostic(stderr.trimmingCharacters(in: .whitespacesAndNewlines)) : AppText("adapters.turnOnTheDeviceFirst", "Ligue o dispositivo primeiro."))
    }

    static func parseSimulators(_ json: String) -> [DeviceTarget] {
        struct List: Decodable { var devices: [String: [Device]] }
        struct Device: Decodable { var udid: String; var name: String; var state: String; var isAvailable: Bool? }
        guard let list = try? JSONDecoder().decode(List.self, from: Data(json.utf8)) else { return [] }
        let all = list.devices.keys.sorted().flatMap { list.devices[$0] ?? [] }.filter { $0.isAvailable != false }
        let targets = all.map { DeviceTarget(id: $0.udid, name: $0.name, platform: .iOSSimulator, isRunning: $0.state == "Booted") }
        return targets.filter(\.isRunning) + targets.filter { !$0.isRunning }
    }

    static func parseAdb(_ text: String) -> [DeviceTarget] {
        text.split(separator: "\n").dropFirst().compactMap { line in
            let parts = line.split(separator: " ", omittingEmptySubsequences: true).map(String.init)
            guard parts.count >= 2, parts[1] == "device" else { return nil }
            let model = parts.first { $0.hasPrefix("model:") }.map { String($0.dropFirst(6)).replacingOccurrences(of: "_", with: " ") }
            return DeviceTarget(id: parts[0], name: model ?? parts[0], platform: .androidEmulator, isRunning: true)
        }
    }
}
