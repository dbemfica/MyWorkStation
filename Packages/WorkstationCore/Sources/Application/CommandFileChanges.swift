import Foundation
import Domain

/// Descobre os arquivos que o agente alterou pelo terminal. Ao fim de cada comando, compara a pasta com a última foto dela
/// e entrega uma ação `.fileChange` com o que mudou, igual à das edições que o próprio agente informa.
@MainActor
final class CommandFileChanges {
    /// Recebe a ação nova e o comando de onde ela veio.
    typealias Insert = @MainActor (_ item: ActivityItem, _ commandID: String) -> Void

    @MainActor
    private final class Turn {
        let port: any WorkspaceCheckpointPort
        let directory: String
        let ref: String
        let insert: Insert
        /// Última foto. Cada comparação parte dela.
        var base: String
        /// Comando mais recente à espera de comparação.
        var command: ActivityItem?
        /// Uma edição informada pelo agente terminou: a foto precisa passar a incluí-la.
        var absorbsEdits = false
        /// Caminhos que o agente já informou e que a foto ainda não inclui.
        var reported: Set<String> = []
        var running: Set<String> = []
        var started = 0
        var worker: Task<Void, Never>?

        init(port: any WorkspaceCheckpointPort, directory: String, ref: String, base: String, insert: @escaping Insert) {
            self.port = port
            self.directory = directory
            self.ref = ref
            self.base = base
            self.insert = insert
        }
    }

    private var turns: [SessionID: Turn] = [:]

    func begin(_ id: SessionID, directory: String, base: String, port: any WorkspaceCheckpointPort, insert: @escaping Insert) {
        turns[id] = Turn(port: port, directory: directory, ref: AuxiliaryText.stepRef(id), base: base, insert: insert)
    }

    func started(_ item: ActivityItem, in id: SessionID) {
        guard item.kind == .command, let turn = turns[id] else { return }
        turn.running.insert(item.id)
        turn.started += 1
    }

    /// Vale também para o comando que falhou: ele pode ter alterado arquivos antes do erro.
    func finished(_ item: ActivityItem, in id: SessionID) {
        guard let turn = turns[id] else { return }
        switch item.kind {
        case .command:
            turn.running.remove(item.id)
            turn.command = item
        case .fileChange where item.state == .completed:
            turn.reported.formUnion((item.input ?? "").split(separator: "\n").map(String.init))
            turn.absorbsEdits = true
        default: return
        }
        // Uma comparação por vez: a que está em curso atende depois o que chegou agora.
        if turn.worker == nil { turn.worker = Task { await Self.work(turn) } }
    }

    /// Espera as comparações pendentes e encerra o acompanhamento do turno.
    func settle(_ id: SessionID) async {
        guard let turn = turns.removeValue(forKey: id) else { return }
        turn.absorbsEdits = false
        await turn.worker?.value
    }

    private static func work(_ turn: Turn) async {
        while turn.command != nil || turn.absorbsEdits {
            let command = turn.command, edits = turn.reported
            let started = turn.started, wasQuiet = turn.running.isEmpty
            turn.command = nil
            turn.absorbsEdits = false
            // Sem resposta do Git, a foto não avança: a próxima comparação cobre este intervalo.
            guard let step = try? await turn.port.changes(since: turn.base, at: turn.directory, ref: turn.ref) else { continue }
            if let command {
                turn.base = step.commit
                // Uma edição que terminou durante a comparação pode ou não estar nela: continua informada até a próxima.
                let output = await patch(step, excluding: turn.reported, directory: turn.directory)
                turn.reported.subtract(edits)
                if !output.isEmpty { turn.insert(item(output, from: command), command.id) }
            } else if wasQuiet, turn.started == started {
                turn.base = step.commit
                turn.reported.subtract(edits)
            }
            // Com um comando em andamento, a foto da edição poderia engolir o que ele alterou: fica para o fim dele.
        }
        turn.worker = nil
    }

    private static func item(_ output: String, from command: ActivityItem) -> ActivityItem {
        let end = command.completedAt ?? Date()
        var item = ActivityItem(id: "arquivos-\(command.id)", runID: command.runID, kind: .fileChange, title: "Arquivos alterados",
                                output: output, state: .completed, startedAt: end, completedAt: end)
        item.subagentID = command.subagentID
        return item
    }

    /// Fora da thread principal: o diff cresce com o que mudou.
    @concurrent private nonisolated static func patch(_ step: WorkspaceStep, excluding reported: Set<String>, directory: String) async -> String {
        let files = PatchFile.excluding(reported, from: PatchFile.split(step.patch), root: step.root, directory: directory)
        return PatchFile.joined(files, limit: ActivityItem.outputLimit)
    }
}
