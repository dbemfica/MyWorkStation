import Foundation
import Darwin
import Domain
import Application

/// Shell do usuário num pseudo-terminal (`openpty` + `posix_spawn` com sessão própria).
/// `TERM=dumb`: o painel mostra texto puro, sem cursor endereçável.
public struct PseudoTerminal: TerminalPort {
    public var environment: [String: String]

    public init(environment: [String: String] = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)) {
        self.environment = environment
    }

    public func start(directory: String, shell: String, columns: Int, rows: Int) async throws -> any TerminalProcess {
        guard FileManager.default.isExecutableFile(atPath: shell) else {
            throw NormalizedError(code: "terminal-shell", message: AppText("adapters.shellNotFoundShell", "Shell não encontrado: \(shell).", shell),
                                  recovery: AppText("adapters.checkTheShellVariable", "Confira a variável SHELL."))
        }
        var master: Int32 = -1, slave: Int32 = -1
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0 else {
            throw NormalizedError(code: "terminal-pty", message: AppText("adapters.couldntOpenAPseudoTerminal", "Não foi possível abrir um pseudo-terminal."))
        }
        let slaveName = String(cString: ptsname(master))

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        // Reabrir o escravo depois do setsid faz dele o terminal de controle do shell.
        posix_spawn_file_actions_addopen(&actions, 0, slaveName, O_RDWR, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        posix_spawn_file_actions_addclose(&actions, master)
        posix_spawn_file_actions_addclose(&actions, slave)
        posix_spawn_file_actions_addchdir(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT))

        var env = environment
        env["TERM"] = "dumb"
        env["PWD"] = directory
        env["MW_TERMINAL"] = "1"
        let name = (shell as NSString).lastPathComponent
        let argv: [String] = ["-\(name)"] // login shell: lê o perfil do usuário
        let envp = EnvironmentSanitizer.sanitize(env).map { "\($0.key)=\($0.value)" }

        var pid: pid_t = 0
        let status = withCStrings(argv) { cArgs in
            withCStrings(envp) { cEnv in posix_spawn(&pid, shell, &actions, &attributes, cArgs, cEnv) }
        }
        close(slave)
        guard status == 0 else {
            close(master)
            throw NormalizedError(code: "terminal-spawn", message: AppText("adapters.couldntStartShellErrorStatus", "Não foi possível iniciar \(shell) (erro \(status)).", shell, "\(status)"))
        }
        return PseudoTerminalProcess(master: master, pid: pid)
    }
}

func withCStrings<R>(_ strings: [String], _ body: ([UnsafeMutablePointer<CChar>?]) -> R) -> R {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    pointers.append(nil)
    defer { pointers.forEach { free($0) } }
    return body(pointers)
}

final class PseudoTerminalProcess: TerminalProcess, @unchecked Sendable {
    let output: AsyncStream<String>
    private let master: Int32
    private let pid: pid_t
    private let handle: FileHandle

    init(master: Int32, pid: pid_t) {
        self.master = master
        self.pid = pid
        self.handle = FileHandle(fileDescriptor: master, closeOnDealloc: false)
        let (stream, continuation) = AsyncStream.makeStream(of: String.self)
        self.output = stream
        let fd = master
        // Leitura bloqueante numa fila própria; EOF/EIO quando o shell sai.
        DispatchQueue.global(qos: .userInitiated).async {
            var buffer = [UInt8](repeating: 0, count: 8192)
            var pending = Data()
            while true {
                let n = read(fd, &buffer, buffer.count)
                if n <= 0 { break }
                pending.append(contentsOf: buffer[0..<n])
                // Evita cortar um caractere UTF-8 ao meio.
                if let text = String(data: pending, encoding: .utf8) {
                    continuation.yield(text)
                    pending.removeAll()
                } else if pending.count > 4 {
                    continuation.yield(String(decoding: pending, as: UTF8.self))
                    pending.removeAll()
                }
            }
            var status: Int32 = 0
            waitpid(pid, &status, 0)
            close(fd)
            continuation.finish()
        }
    }

    func write(_ text: String) async {
        let data = Data(text.utf8)
        data.withUnsafeBytes { raw in
            var offset = 0
            while offset < raw.count {
                let n = Darwin.write(master, raw.baseAddress!.advanced(by: offset), raw.count - offset)
                if n <= 0 { break }
                offset += n
            }
        }
    }

    func resize(columns: Int, rows: Int) async {
        var size = winsize(ws_row: UInt16(clamping: rows), ws_col: UInt16(clamping: columns), ws_xpixel: 0, ws_ypixel: 0)
        _ = ioctl(master, TIOCSWINSZ, &size)
    }

    func terminate() async {
        kill(pid, SIGHUP)
    }
}
