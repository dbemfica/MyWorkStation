import Foundation
import Domain
import Application

/// Guarda o que um runtime faz sem um pedido do usuário: listas de tarefas e eventos de cada turno próprio.
final class SignalLog: @unchecked Sendable {
    struct Turn { var session: SessionID; var events: [AgentEvent] = []; var isFinished = false }
    private let lock = NSLock()
    private var _turns: [Turn] = []
    private var _tasks: [[BackgroundTask]] = []
    private var _goals: [SessionGoal?] = []
    var goals: [SessionGoal?] { lock.withLock { _goals } }
    private var task: Task<Void, Never>?
    var turns: [Turn] { lock.withLock { _turns } }
    var tasks: [[BackgroundTask]] { lock.withLock { _tasks } }

    init(_ runtime: any AgentRuntimePort) {
        let signals = runtime.sessionSignals()
        task = Task { [weak self] in
            for await signal in signals { self?.record(signal) }
        }
    }
    deinit { task?.cancel() }

    private func record(_ signal: AgentSessionSignal) {
        switch signal {
        case .backgroundTasksChanged(_, let tasks): lock.withLock { _tasks.append(tasks) }
        case .goalChanged(_, let goal): lock.withLock { _goals.append(goal) }
        case .turnStarted(let id, let events):
            let index = lock.withLock { _turns.append(Turn(session: id)); return _turns.count - 1 }
            Task { [weak self] in
                do { for try await event in events { self?.update(index) { $0.events.append(event) } } } catch {}
                self?.update(index) { $0.isFinished = true }
            }
        }
    }

    private func update(_ index: Int, _ change: (inout Turn) -> Void) { lock.withLock { change(&_turns[index]) } }

    func waitUntil(_ condition: (SignalLog) -> Bool) async {
        for _ in 0..<400 where !condition(self) { try? await Task.sleep(for: .milliseconds(5)) }
    }
}

extension AgentEvent {
    /// Execução aceita, para os testes que não conhecem o id gerado.
    var acceptedRun: RunID? {
        if case .accepted(let run, _) = self { return run }
        return nil
    }
}
