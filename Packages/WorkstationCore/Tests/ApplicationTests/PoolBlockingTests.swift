import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Quem segura uma thread do pool do Swift Concurrency trava todos os outros quando há poucos núcleos, como no CI.
@Suite("Threads do pool livres")
struct PoolBlockingTests {
    /// Anota a fila em que a gravação roda.
    private final class QueueRecorder: PersistencePort, @unchecked Sendable {
        private let lock = NSLock()
        private var _labels: [String] = []
        var labels: [String] { lock.withLock { _labels } }

        func load() -> PersistenceLoadResult { .empty }
        func save(_ state: PersistedState) throws {
            let label = String(cString: __dispatch_queue_get_label(nil))
            lock.withLock { _labels.append(label) }
        }
    }

    /// Executa uma tarefa numa única fila, para revelar se ela a ocupa enquanto espera.
    private final class SingleQueue: TaskExecutor {
        let queue = DispatchQueue(label: "teste.fila-unica")
        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
        }
    }

    private final class Flag: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        var isSet: Bool { lock.withLock { value } }
        func set() { lock.withLock { value = true } }
    }

    @MainActor
    @Test("a gravação em disco não ocupa o pool")
    func writingStaysOffThePool() async {
        let store = QueueRecorder()
        let saver = StateSaver(store: store, delay: .seconds(60)) {
            PersistedState(sessions: [], selectedSessionID: nil, preferences: Preferences())
        }
        saver.markDirty()
        #expect(await saver.drain())
        #expect(!store.labels.isEmpty)
        #expect(store.labels.allSatisfy { !$0.contains("cooperative") }, "filas: \(store.labels)")
    }

    @Test("a leitura de arquivos segura e cancelada libera a thread")
    func heldFilesReleaseTheThread() async throws {
        let port = FakeProjectFiles(["/p": ["a.txt"]])
        port.hold("/p")
        let files = try await expectFreeThread(started: { port.reads.count == 1 }, release: { port.release("/p") }) {
            try await port.files(in: "/p")
        }
        #expect(files == ["a.txt"], "a resposta atrasada ainda chega depois do cancelamento")
    }

    @Test("a leitura de referências segura e cancelada libera a thread")
    func heldReferencesReleaseTheThread() async throws {
        let port = FakeReferences()
        port.hold("exemplo/app")
        let items = try await expectFreeThread(started: { port.calls.count == 1 }, release: { port.release("exemplo/app") }) {
            try await port.openReferences(repository: "exemplo/app")
        }
        #expect(items.isEmpty)
    }

    /// Cancela a operação segura e confere que outro trabalho ainda roda na mesma fila antes de liberá-la.
    private func expectFreeThread<T: Sendable>(started: () -> Bool, release: () -> Void,
                                               _ operation: @escaping @Sendable () async throws -> T) async throws -> T {
        let executor = SingleQueue(), flag = Flag()
        let task = Task.detached(executorPreference: executor) { try await operation() }
        await wait(started)
        task.cancel()
        // Dá à espera cancelada a chance de voltar a rodar antes de disputar a fila.
        try? await Task.sleep(for: .milliseconds(20))
        executor.queue.async { flag.set() }
        await wait { flag.isSet }
        #expect(flag.isSet, "a espera cancelada ocupa a thread")
        release()
        return try await task.value
    }

    private func wait(_ condition: () -> Bool) async {
        for _ in 0..<400 where !condition() { try? await Task.sleep(for: .milliseconds(5)) }
    }
}
