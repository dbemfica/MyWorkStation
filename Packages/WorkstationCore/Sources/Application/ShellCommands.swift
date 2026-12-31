import Foundation
import Domain

/// Roda um comando do usuário num shell próprio, sem entrada de teclado.
public protocol ShellCommandPort: Sendable {
    func start(_ command: String, directory: String, shell: String) async throws -> any ShellExecution
}

/// Comando em execução. `output` termina quando o comando sai; só então `exitCode` vale.
public protocol ShellExecution: Sendable {
    var output: AsyncStream<String> { get }
    var exitCode: Int32 { get async }
    /// Encerra o comando e os processos que ele abriu.
    func terminate() async
}

/// Comandos digitados com `!`: rodam direto na pasta da sessão e aparecem na conversa, sem passar pelo agente.
@MainActor
public final class ShellCommandsController {
    private final class Entry {
        let session: SessionID
        let output = ShellOutput()
        var execution: (any ShellExecution)?
        var isStopped = false

        init(session: SessionID) { self.session = session }
    }

    /// Quanto da saída vai ao agente quando o usuário anexa o comando.
    static let attachmentLimit = 12_000

    private let sessions: SessionsController
    private let port: any ShellCommandPort
    private let shell: String
    private let home: String
    private let outputInterval: Duration
    private var entries: [String: Entry] = [:]

    public init(sessions: SessionsController, port: any ShellCommandPort, shell: String,
                home: String = NSHomeDirectory(), outputInterval: Duration = .milliseconds(50)) {
        self.sessions = sessions
        self.port = port
        self.shell = shell
        self.home = home
        self.outputInterval = outputInterval
        sessions.onUserCommandsRemoved = { [weak self] ids in ids.forEach { self?.stop($0) } }
    }

    /// Comandos em execução agora.
    public var runningCount: Int { entries.count }

    /// Roda o comando do rascunho, mesmo com o agente trabalhando. Anexos e contexto ficam para a próxima mensagem.
    @discardableResult
    public func runDraft(_ id: SessionID) -> Bool {
        guard let session = sessions.session(id), let command = ShellDraft.command(in: session.draft) else { return false }
        let directory = session.workingDirectory ?? home
        var item = ActivityItem(id: "usuario-\(UUID().uuidString)", kind: .command, title: command, input: directory)
        item.startedByUser = true
        let activity = item.id
        let entry = Entry(session: id)
        entries[activity] = entry
        sessions.updateDraft(id, "")
        sessions.mutate(id) { $0.startActivity(item) }
        Task { await run(command, in: directory, activity: activity, entry: entry) }
        return true
    }

    public func stop(_ activity: String) {
        guard let entry = entries[activity] else { return }
        entry.isStopped = true
        if let execution = entry.execution { Task { await execution.terminate() } }
    }

    public func sessionsRemoved(_ ids: Set<SessionID>) {
        for (activity, entry) in entries where ids.contains(entry.session) { stop(activity) }
    }

    /// Encerra tudo antes de o app sair.
    public func stopAll() async {
        for entry in entries.values {
            entry.isStopped = true
            await entry.execution?.terminate()
        }
    }

    /// Leva o comando e o fim da saída para o contexto da próxima mensagem ao agente.
    public func attach(_ activity: String, to id: SessionID) {
        guard let item = sessions.session(id)?.activities.first(where: { $0.id == activity }) else { return }
        let title = item.title.replacingOccurrences(of: "\n", with: " ")
        let isCut = item.output.count > Self.attachmentLimit
        let output = isCut ? "[início cortado]\n" + item.output.suffix(Self.attachmentLimit) : item.output
        let state = item.exitCode.map { "Código de saída: \($0)" } ?? (item.state == .running ? "Ainda em execução" : "Interrompido")
        let scope = "Comando rodado pelo usuário no terminal\n$ \(item.title)\n\(state)" + (output.isEmpty ? "" : "\nSaída:\n\(output)")
        sessions.addContext(id, ContextItem(kind: .note, source: nil, title: "Comando: " + (title.count > 60 ? title.prefix(60) + "…" : title),
                                            externalID: nil, scope: scope))
    }

    private func run(_ command: String, in directory: String, activity: String, entry: Entry) async {
        do {
            let execution = try await port.start(command, directory: directory, shell: shell)
            entry.execution = execution
            if entry.isStopped { await execution.terminate() }
            await receive(execution.output, activity: activity, entry: entry)
            let code = await execution.exitCode
            let last = await entry.output.snapshot()
            finish(activity, entry, last, exitCode: Int(code), state: entry.isStopped ? .declined : code == 0 ? .completed : .failed)
        } catch {
            let message = (error as? NormalizedError)?.message ?? CredentialRedaction.redact(error.localizedDescription)
            finish(activity, entry, (message, false), exitCode: nil, state: .failed)
        }
    }

    /// Lê e limpa a saída fora da thread principal; a tela recebe no máximo uma publicação por intervalo.
    private func receive(_ output: AsyncStream<String>, activity: String, entry: Entry) async {
        let interval = outputInterval, buffer = entry.output
        await Task.detached(priority: .userInitiated) { [weak self] in
            for await chunk in output where await buffer.append(chunk) {
                Task.detached { [weak self] in
                    try? await Task.sleep(for: interval)
                    let text = await buffer.snapshot()
                    await self?.publish(activity, text)
                }
            }
        }.value
    }

    private func publish(_ activity: String, _ output: ShellOutput.Text) {
        // Um lote que sobrou do fim do comando não muda o item já fechado.
        guard let entry = entries[activity] else { return }
        sessions.mutate(entry.session, .stream(message: nil, activities: [activity])) { $0.setOutput(output.text, cut: output.isCut, of: activity) }
    }

    private func finish(_ activity: String, _ entry: Entry, _ output: ShellOutput.Text, exitCode: Int?, state: ActivityItem.State) {
        entries[activity] = nil
        sessions.mutate(entry.session) {
            $0.setOutput(output.text, cut: output.isCut, of: activity)
            $0.updateActivity(ActivityUpdate(id: activity, exitCode: exitCode, state: state))
        }
    }
}

/// Saída acumulada de um comando, sem sequências de controle e com memória limitada.
actor ShellOutput {
    typealias Text = (text: String, isCut: Bool)

    /// Uma linha sem fim é quebrada aqui, para o limite de linhas também limitar os bytes.
    private static let lineLimit = 16 * 1024
    private var scrollback = TerminalScrollback(maxLines: 2000)
    private var lineLength = 0
    private var isScheduled = false

    /// Devolve `true` quando é preciso agendar uma publicação.
    func append(_ chunk: String) -> Bool {
        if let end = chunk.utf8.lastIndex(of: UInt8(ascii: "\n")) {
            lineLength = chunk.utf8.distance(from: end, to: chunk.utf8.endIndex) - 1
        } else {
            lineLength += chunk.utf8.count
        }
        scrollback.append(chunk)
        if lineLength > Self.lineLimit {
            scrollback.append("\n")
            lineLength = 0
        }
        defer { isScheduled = true }
        return !isScheduled
    }

    func snapshot() -> Text {
        isScheduled = false
        var text = scrollback.text
        while text.hasSuffix("\n") { text.removeLast() }
        return (text, scrollback.droppedLines > 0)
    }
}
