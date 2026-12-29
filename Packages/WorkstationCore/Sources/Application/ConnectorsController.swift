import Foundation
import Observation
import Domain

/// Coordena estado, ações e navegação dos conectores. Uma falha tem escopo do conector afetado.
@MainActor
@Observable
public final class ConnectorsController {
    public let registry: ConnectorRegistry
    public private(set) var states: [ConnectorID: ConnectionState] = [:]
    public private(set) var capabilities: [ConnectorID: [Capability: CapabilityStatus]] = [:]
    public private(set) var enabled: Set<ConnectorID>
    public private(set) var busy: Set<ConnectorID> = []
    public private(set) var destination: Destination = .agents
    /// Chamado quando a lista de conectores habilitados muda (para persistência).
    @ObservationIgnored public var onEnabledChange: ((Set<ConnectorID>) -> Void)?
    /// Chamado após mudanças de estado (ex.: recarregar modelos de agentes).
    @ObservationIgnored public var onStateChange: ((ConnectorID, ConnectionState) -> Void)?

    public init(registry: ConnectorRegistry, enabled: Set<ConnectorID>) {
        self.registry = registry
        self.enabled = enabled
        for d in registry.descriptors { states[d.id] = .checking }
    }

    public var descriptors: [ConnectorDescriptor] { registry.descriptors }

    public var railItems: [RailItem] {
        RailComposer.compose(descriptors: registry.descriptors, states: states, enabled: enabled, capabilities: capabilities)
    }

    public func isEnabled(_ id: ConnectorID) -> Bool { enabled.contains(id) }

    public func navigate(to destination: Destination) {
        self.destination = RailComposer.resolve(route: destination, in: railItems)
    }

    func confirmDetails(_ details: ConnectionDetails, for id: ConnectorID) {
        guard states[id]?.isEstablished == true else { return }
        states[id] = .ready(details)
    }

    public func refreshAll() async {
        await withTaskGroup(of: Void.self) { group in
            for d in registry.descriptors {
                group.addTask { await self.refresh(d.id) }
            }
        }
    }

    public func refresh(_ id: ConnectorID) async {
        guard let connector = registry.connector(id) else { return }
        let prerequisite = await connector.checkPrerequisites()
        let state: ConnectionState
        switch prerequisite {
        case .toolMissing, .incompatibleVersion, .unavailable:
            state = prerequisite
        default:
            state = enabled.contains(id) ? await connector.currentState() : .disconnected
        }
        await apply(state, to: id, connector: connector)
    }

    public func setEnabled(_ id: ConnectorID, _ value: Bool) async {
        if value {
            enabled.insert(id)
            onEnabledChange?(enabled)
            await refresh(id)
        } else {
            await disconnect(id)
        }
    }

    public func connect(_ id: ConnectorID) async {
        await perform(id) { await $0.connect() }
        if states[id]?.isEstablished == true, !enabled.contains(id) {
            enabled.insert(id)
            onEnabledChange?(enabled)
        }
    }

    public func testConnection(_ id: ConnectorID) async { await perform(id) { await $0.testConnection() } }
    public func reconnect(_ id: ConnectorID) async { await perform(id) { await $0.reconnect() } }

    public func disconnect(_ id: ConnectorID) async {
        await perform(id) { await $0.disconnect() }
        if enabled.remove(id) != nil { onEnabledChange?(enabled) }
        destination = RailComposer.resolve(route: destination, in: railItems)
    }

    public func run(_ action: ConnectorAction, on id: ConnectorID) async {
        switch action {
        case .connect: await connect(id)
        case .testConnection: await testConnection(id)
        case .reconnect: await reconnect(id)
        case .disconnect: await disconnect(id)
        }
    }

    private func perform(_ id: ConnectorID, _ body: @Sendable (any WorkstationConnector) async -> ConnectionState) async {
        guard let connector = registry.connector(id), !busy.contains(id) else { return }
        busy.insert(id)
        defer { busy.remove(id) }
        let state = await body(connector)
        await apply(state, to: id, connector: connector)
    }

    private func apply(_ state: ConnectionState, to id: ConnectorID, connector: any WorkstationConnector) async {
        states[id] = state
        if state.isEstablished {
            capabilities[id] = await connector.capabilities()
        } else {
            capabilities[id] = nil
        }
        destination = RailComposer.resolve(route: destination, in: railItems)
        onStateChange?(id, state)
    }
}
