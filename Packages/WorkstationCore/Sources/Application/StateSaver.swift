import Foundation
import Domain

/// Codifica e grava fora da thread principal, uma escrita por vez. A fila própria evita que um disco lento ocupe
/// uma thread do pool do Swift Concurrency.
private actor StateWriter {
    private let store: any PersistencePort
    private let queue = DispatchSerialQueue(label: "StateWriter")
    nonisolated var unownedExecutor: UnownedSerialExecutor { queue.asUnownedSerialExecutor() }

    init(store: any PersistencePort) { self.store = store }

    func write(_ state: PersistedState) -> Bool {
        do { try store.save(state); return true } catch { return false }
    }
}

/// Coordena a gravação do estado: junta mudanças próximas, tira o retrato no ator principal e entrega a
/// escrita a um único gravador. Se algo muda durante uma escrita, a próxima leva só a versão mais nova.
@MainActor
public final class StateSaver {
    private let writer: StateWriter
    private let scheduler: any PaceScheduler
    private let delay: Duration
    private let maxDelay: Duration
    private let prepare: () -> Void
    private let capture: () -> PersistedState?

    /// Avisa quando uma gravação falha; a versão continua pendente até a próxima mudança.
    public var onFailure: (() -> Void)?

    /// Revisão do estado em memória e última revisão confirmada no disco.
    public private(set) var revision: UInt64 = 0
    public private(set) var committed: UInt64 = 0

    private var timer: PaceWait?
    private var deadline = Duration.zero
    /// Prazo final da espera atual: uma resposta longa muda o estado sem parar e não pode adiar a gravação para sempre.
    private var latest = Duration.zero
    private var writing: Task<Bool, Never>?
    var isWriting: Bool { writing != nil }
    private var isPreparing = false
    private var wantsWrite = false

    /// - Parameters:
    ///   - delay: tempo sem mudanças antes de gravar.
    ///   - maxDelay: maior espera desde a primeira mudança ainda não gravada, mesmo que outras continuem chegando.
    ///   - prepare: leva para o estado o que ainda está em trânsito (trechos de texto). As mudanças que ela
    ///     provoca entram no retrato seguinte e não agendam outra gravação.
    ///   - capture: retrato completo do estado, sem referências à interface; `nil` quando o dono do estado já foi
    ///     liberado, e então não há o que gravar.
    public init(store: any PersistencePort, delay: Duration = .milliseconds(400), maxDelay: Duration = .seconds(5),
                scheduler: any PaceScheduler = SystemPaceScheduler.shared, prepare: @escaping () -> Void = {}, capture: @escaping () -> PersistedState?) {
        self.writer = StateWriter(store: store)
        self.scheduler = scheduler
        self.delay = delay
        self.maxDelay = maxDelay
        self.prepare = prepare
        self.capture = capture
    }

    /// O estado mudou: grava depois de um intervalo sem novas mudanças, ou no prazo máximo se elas não pararem.
    public func markDirty() {
        revision += 1
        guard !isPreparing else { return }
        let now = scheduler.now
        if timer == nil { latest = now + maxDelay }
        deadline = min(now + delay, latest)
        if timer == nil { startTimer() }
    }

    /// Uma espera só: as mudanças que chegam durante ela apenas adiam o prazo, conferido quando ela termina.
    private func startTimer() {
        timer = scheduler.schedule(at: deadline) { [weak self] in
            guard let self else { return }
            timer = nil
            if scheduler.now < deadline { startTimer() } else { saveSoon() }
        }
    }

    /// Conclui o que falta gravar, para encerrar o app. Repete se o estado mudar durante a espera e tenta de
    /// novo uma vez em caso de falha. Devolve `false` quando a última versão não pôde ser gravada.
    public func drain() async -> Bool {
        timer?.cancel()
        timer = nil
        // Um agente que continua escrevendo mudaria o estado para sempre: depois de algumas voltas, vale a última gravada.
        var passes = 0
        var failures = 0
        while true {
            if let writing {
                _ = await writing.value
                continue
            }
            prepareState()
            guard passes == 0 || revision != committed, passes < Self.maxPasses else { return true }
            let saved = await startWrite().value
            if saved {
                passes += 1
                failures = 0
            } else {
                failures += 1
                if failures > 1 { return false }
            }
        }
    }

    /// Grava já o estado de agora, para uma ação que só pode seguir depois do registro. Devolve `false` se a gravação falhou.
    public func commit() async -> Bool {
        prepareState()
        let target = revision
        while let writing { _ = await writing.value }
        guard committed < target else { return true }
        timer?.cancel()
        timer = nil
        prepareState()
        return await startWrite().value
    }

    private static let maxPasses = 5

    private func saveSoon() {
        guard writing == nil else { wantsWrite = true; return }
        prepareState()
        startWrite()
    }

    private func prepareState() {
        isPreparing = true
        prepare()
        isPreparing = false
    }

    @discardableResult
    private func startWrite() -> Task<Bool, Never> {
        wantsWrite = false
        let captured = revision
        guard let state = capture() else {
            committed = captured
            return Task { true }
        }
        let task = Task { [writer] in
            let saved = await writer.write(state)
            finish(captured, saved: saved)
            return saved
        }
        writing = task
        return task
    }

    private func finish(_ captured: UInt64, saved: Bool) {
        writing = nil
        if saved { committed = max(committed, captured) } else { onFailure?() }
        if wantsWrite { saveSoon() }
    }
}
