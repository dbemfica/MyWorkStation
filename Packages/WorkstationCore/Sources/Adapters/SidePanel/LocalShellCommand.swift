import Foundation
import Darwin
import Domain
import Application

/// Roda um comando com `$SHELL -l -c`, sem entrada e num grupo de processos próprio. Saída e erro chegam juntos.
public struct LocalShellCommand: ShellCommandPort {
    private let environment: [String: String]

    public init(environment: [String: String] = EnvironmentSanitizer.sanitize(ProcessInfo.processInfo.environment)) {
        self.environment = environment
    }

    static func arguments(shell: String, command: String) -> [String] { [shell, "-l", "-c", command] }

    func childEnvironment(directory: String) -> [String: String] {
        EnvironmentSanitizer.sanitize(environment.merging(["TERM": "dumb", "PWD": directory, "MW_TERMINAL": "1"]) { $1 })
    }

    public func start(_ command: String, directory: String, shell: String) async throws -> any ShellExecution {
        guard FileManager.default.isExecutableFile(atPath: shell) else {
            throw NormalizedError(code: "shell-missing", message: AppText("adapters.shellNotFoundShell", "Shell não encontrado: \(shell).", shell), recovery: AppText("adapters.checkTheShellVariable", "Confira a variável SHELL."))
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw NormalizedError(code: "shell-folder", message: AppText("adapters.folderNotFoundDirectory", "Pasta não encontrada: \(directory).", directory))
        }
        var ends: [Int32] = [-1, -1]
        guard pipe(&ends) == 0 else { throw NormalizedError(code: "shell-pipe", message: AppText("adapters.couldntOpenTheCommandOutput", "Não foi possível abrir a saída do comando.")) }
        // Outro processo aberto pelo app não pode herdar a saída e mantê-la aberta.
        for end in ends { _ = fcntl(end, F_SETFD, FD_CLOEXEC) }

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addopen(&actions, 0, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, ends[1], 1)
        posix_spawn_file_actions_adddup2(&actions, ends[1], 2)
        posix_spawn_file_actions_addchdir(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // As threads do app bloqueiam sinais, e o filho herdaria o bloqueio: Interromper não teria efeito.
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&attributes, &none)
        posix_spawnattr_setsigdefault(&attributes, &all)
        posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_SETSID | POSIX_SPAWN_CLOEXEC_DEFAULT
                                                        | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))

        var pid: pid_t = 0
        let status = withCStrings(Self.arguments(shell: shell, command: command)) { arguments in
            withCStrings(childEnvironment(directory: directory).map { "\($0.key)=\($0.value)" }) { variables in
                posix_spawn(&pid, shell, &actions, &attributes, arguments, variables)
            }
        }
        close(ends[1])
        guard status == 0 else {
            close(ends[0])
            throw NormalizedError(code: "shell-spawn", message: AppText("adapters.couldntStartShellErrorStatus", "Não foi possível iniciar \(shell) (erro \(status)).", shell, "\(status)"))
        }
        return LocalShellExecution(pid: pid, descriptor: ends[0])
    }
}

final class LocalShellExecution: ShellExecution, @unchecked Sendable {
    private static let chunk = 16 * 1024
    /// O que cabe no canal: depois do fim do comando, só isso ainda é dele.
    private static let drainLimit = 128 * 1024

    let output: AsyncStream<String>
    private let pid: pid_t
    private let lock = NSLock()
    /// Código de saída; `nil` com o comando em execução. Depois do fim, o número do processo pode ser de outro.
    private var status: Int32?

    init(pid: pid_t, descriptor: Int32) {
        self.pid = pid
        // Uma enxurrada de saída descarta o meio em vez de crescer sem limite.
        let (stream, continuation) = AsyncStream.makeStream(of: String.self, bufferingPolicy: .bufferingNewest(512))
        output = stream
        // Thread própria: um comando longo não ocupa a fila compartilhada.
        Thread.detachNewThread { [self] in
            read(descriptor, into: continuation)
            close(descriptor)
            while !reap(options: 0) {}
            continuation.finish()
        }
    }

    var exitCode: Int32 { get async { lock.withLock { status ?? -1 } } }

    func terminate() async {
        signalGroup(SIGTERM)
        Task.detached { [self] in
            try? await Task.sleep(for: .seconds(2))
            signalGroup(SIGKILL)
        }
    }

    private func signalGroup(_ signal: Int32) {
        lock.withLock { if status == nil { kill(-pid, signal) } }
    }

    private func read(_ descriptor: Int32, into continuation: AsyncStream<String>.Continuation) {
        var buffer = [UInt8](repeating: 0, count: Self.chunk)
        var decoder = UTF8Chunks()
        var remaining = Self.drainLimit
        while true {
            let ended = reap(options: WNOHANG)
            var poller = pollfd(fd: descriptor, events: Int16(POLLIN), revents: 0)
            let ready = poll(&poller, 1, ended ? 0 : 100)
            if ready < 0, errno == EINTR { continue }
            if ready == 0 {
                if ended { return }
                continue
            }
            let count = Darwin.read(descriptor, &buffer, buffer.count)
            guard count > 0 else { return }
            let text = decoder.append(buffer[..<count])
            if !text.isEmpty { continuation.yield(text) }
            if ended {
                remaining -= count
                if remaining <= 0 { return }
            }
        }
    }

    /// `true` depois que o comando saiu.
    private func reap(options: Int32) -> Bool {
        if lock.withLock({ status != nil }) { return true }
        if options == 0 {
            // Espera sem recolher: enquanto ninguém recolhe, o número do processo continua dele.
            var info = siginfo_t()
            while waitid(P_PID, id_t(pid), &info, WEXITED | WNOWAIT) != 0, errno == EINTR {}
        }
        return lock.withLock {
            var raw: Int32 = 0
            let result = waitpid(pid, &raw, WNOHANG)
            if result == 0 { return false }
            if result < 0, errno == EINTR { return false }
            let signal = raw & 0x7F
            status = result < 0 ? -1 : signal == 0 ? (raw >> 8) & 0xFF : 128 + signal
            return true
        }
    }
}

/// Junta leituras sem cortar um caractere UTF-8 ao meio.
struct UTF8Chunks {
    private var pending: [UInt8] = []

    mutating func append(_ bytes: some Sequence<UInt8>) -> String {
        pending += bytes
        var end = pending.count
        // Procura, nos últimos 3 bytes, um caractere que ainda não chegou inteiro.
        for back in 1...3 where back <= pending.count {
            let byte = pending[pending.count - back]
            if byte & 0xC0 == 0x80 { continue }
            let length = byte >= 0xF0 ? 4 : byte >= 0xE0 ? 3 : byte >= 0xC0 ? 2 : 1
            if length > back, byte < 0xF8 { end = pending.count - back }
            break
        }
        defer { pending.removeFirst(end) }
        return String(decoding: pending[..<end], as: UTF8.self)
    }
}
