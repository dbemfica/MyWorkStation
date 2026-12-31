import Domain

/// Carrega os modelos realmente disponíveis para as contas conectadas.
/// A falha de um provedor não esconde os modelos dos demais.
public struct AgentCatalog: Sendable {
    public struct Result: Sendable {
        public var models: [ModelDescriptor]
        public var notes: [ConnectorID: AppText]
        /// Falhas de uma conta, separadas para não aparecerem em outra do mesmo agente.
        public var accountNotes: [AgentAccountRef: AppText] = [:]
    }

    private static let failure = AppText("core.couldntLoadThisAccountsModelsTest", "Não foi possível carregar os modelos desta conta. Teste a conexão em Configurações.")

    public init() {}

    public func load(runtimes: [any AgentRuntimePort], unavailable: [ConnectorID: AppText]) async -> Result {
        var models: [ModelDescriptor] = []
        var notes = unavailable
        await withTaskGroup(of: (ConnectorID, Swift.Result<[ModelDescriptor], Error>).self) { group in
            for runtime in runtimes {
                group.addTask {
                    do { return (runtime.providerID, .success(try await runtime.availableModels())) }
                    catch { return (runtime.providerID, .failure(error)) }
                }
            }
            var byProvider: [ConnectorID: [ModelDescriptor]] = [:]
            for await (id, result) in group {
                switch result {
                case .success(let list): byProvider[id] = list
                case .failure: notes[id] = Self.failure
                }
            }
            for runtime in runtimes { models += byProvider[runtime.providerID] ?? [] }
        }
        return Result(models: models, notes: notes)
    }

    /// Uma lista por conta: o mesmo modelo pode aparecer em duas. A falha de uma conta não esconde a outra.
    public func load(accounts: [(ref: AgentAccountRef, runtime: any AgentRuntimePort)], unavailable: [ConnectorID: AppText]) async -> Result {
        var failures: [AgentAccountRef: AppText] = [:]
        var lists: [AgentAccountRef: [ModelDescriptor]] = [:]
        await withTaskGroup(of: (AgentAccountRef, [ModelDescriptor]?).self) { group in
            for (ref, runtime) in accounts {
                group.addTask { (ref, try? await runtime.availableModels()) }
            }
            for await (ref, list) in group { lists[ref] = list }
        }
        var models: [ModelDescriptor] = []
        for (ref, _) in accounts {
            guard let list = lists[ref] else {
                failures[ref] = Self.failure
                continue
            }
            models += list.map { model in
                var model = model
                model.accountID = ref.accountID
                return model
            }
        }
        return Result(models: models, notes: unavailable, accountNotes: failures)
    }
}

/// Ordena recargas simultâneas: uma que começou antes não substitui o resultado de outra mais nova.
public struct LoadOrder: Sendable {
    private var started = 0
    private var published = 0

    public init() {}

    public mutating func begin() -> Int {
        started += 1
        return started
    }

    /// `true` se o resultado ainda é o mais novo; nesse caso ele passa a ser o publicado.
    public mutating func accepts(_ load: Int) -> Bool {
        guard load > published else { return false }
        published = load
        return true
    }
}
