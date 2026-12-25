import Foundation

/// Localiza executáveis oficiais. Apps abertos pelo Finder não herdam o PATH do terminal,
/// então a busca combina: caminho indicado pelo usuário, PATH do processo, diretórios
/// comuns de instalação e o PATH do shell de login do usuário.
public struct ExecutableLocator: Sendable {
    public typealias Probe = @Sendable (String) -> Bool
    let isExecutable: Probe
    let loginShellPath: @Sendable () async -> String?
    let processPath: String
    let home: String

    public init(isExecutable: @escaping Probe = { FileManager.default.isExecutableFile(atPath: $0) },
                loginShellPath: @escaping @Sendable () async -> String? = ExecutableLocator.readLoginShellPath,
                processPath: String = ProcessInfo.processInfo.environment["PATH"] ?? "",
                home: String = NSHomeDirectory()) {
        self.isExecutable = isExecutable
        self.loginShellPath = loginShellPath
        self.processPath = processPath
        self.home = home
    }

    public enum Source: String, Sendable { case manual, processPath, commonLocation, loginShell }

    public struct Found: Sendable, Equatable {
        public let path: String
        public let source: Source
    }

    public var commonDirectories: [String] {
        ["/opt/homebrew/bin", "/usr/local/bin", "\(home)/.local/bin", "\(home)/.npm-global/bin",
         "\(home)/.bun/bin", "\(home)/.volta/bin", "\(home)/bin", "/usr/bin"]
    }

    public func locate(_ name: String, manualPath: String?) async -> Found? {
        if let manualPath, !manualPath.isEmpty {
            let expanded = (manualPath as NSString).expandingTildeInPath
            return isExecutable(expanded) ? Found(path: expanded, source: .manual) : nil
        }
        for dir in processPath.split(separator: ":").map(String.init) where !dir.isEmpty {
            let p = "\(dir)/\(name)"
            if isExecutable(p) { return Found(path: p, source: .processPath) }
        }
        for dir in commonDirectories {
            let p = "\(dir)/\(name)"
            if isExecutable(p) { return Found(path: p, source: .commonLocation) }
        }
        if let shellPath = await loginShellPath() {
            for dir in shellPath.split(separator: ":").map(String.init) where !dir.isEmpty {
                let p = "\(dir)/\(name)"
                if isExecutable(p) { return Found(path: p, source: .loginShell) }
            }
        }
        return nil
    }

    /// Lê o PATH do shell de login (`$SHELL -l -c 'printf %s "$PATH"'`), com limite de tempo.
    public static let readLoginShellPath: @Sendable () async -> String? = {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        guard let result = try? await ProcessRunner().run(shell, ["-l", "-c", "printf %s \"$PATH\""], workingDirectory: nil, timeout: 5),
              result.exitCode == 0 else { return nil }
        return result.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Compara versões semânticas simples ("0.179.0", "2.92.0").
public struct SemanticVersion: Comparable, Sendable, CustomStringConvertible {
    public let parts: [Int]
    public init?(_ text: String) {
        guard let match = text.firstMatch(of: /(\d+)\.(\d+)(?:\.(\d+))?/) else { return nil }
        parts = [Int(match.1) ?? 0, Int(match.2) ?? 0, Int(match.3 ?? "0") ?? 0]
    }
    public static func < (a: Self, b: Self) -> Bool { a.parts.lexicographicallyPrecedes(b.parts) }
    public var description: String { parts.map(String.init).joined(separator: ".") }
}
