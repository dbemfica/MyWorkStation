import Foundation

/// Segura respostas por chave até o teste liberar. A espera é suspensa, sem consulta repetida, e continua segura
/// mesmo com a tarefa cancelada: simula uma resposta atrasada sem ocupar uma thread do pool.
final class HoldGate: @unchecked Sendable {
    private let lock = NSLock()
    private var held: Set<String> = []
    private var waiting: [String: [CheckedContinuation<Void, Never>]] = [:]

    func hold(_ key: String) { lock.withLock { _ = held.insert(key) } }

    func release(_ key: String) {
        let ready = lock.withLock {
            held.remove(key)
            return waiting.removeValue(forKey: key) ?? []
        }
        for continuation in ready { continuation.resume() }
    }

    func wait(_ key: String) async {
        await withCheckedContinuation { continuation in
            let isHeld = lock.withLock {
                guard held.contains(key) else { return false }
                waiting[key, default: []].append(continuation)
                return true
            }
            if !isHeld { continuation.resume() }
        }
    }
}
