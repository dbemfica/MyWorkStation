import Domain

public struct RailItem: Hashable, Sendable, Identifiable {
    public let id: String
    public let title: AppText
    public let symbol: String
    public let destination: Destination
    public let connectorID: ConnectorID?
    public let isOffline: Bool
    public let brandMark: String?

    public init(id: String, title: AppText, symbol: String, destination: Destination,
                connectorID: ConnectorID? = nil, isOffline: Bool = false, brandMark: String? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.destination = destination
        self.connectorID = connectorID
        self.isOffline = isOffline
        self.brandMark = brandMark
    }
}

/// Compõe o trilho a partir dos descritores registrados. Nenhum conector específico
/// é conhecido aqui: incluir um conector exige apenas registro e descritor.
public enum RailComposer {
    public static let nativeLeading: [RailItem] = [
        RailItem(id: "native.dashboard", title: AppText("core.dashboard", "Dashboard"), symbol: "square.grid.2x2.fill", destination: .dashboard),
        RailItem(id: "native.agents", title: AppText("core.agents", "Agentes"), symbol: "sparkles", destination: .agents),
        RailItem(id: "native.inbox", title: AppText("core.inbox", "Entrada"), symbol: "tray", destination: .inbox),
        RailItem(id: "native.git", title: AppText("core.git", "Git"), symbol: "arrow.triangle.branch", destination: .git),
    ]
    public static let nativeTrailing: [RailItem] = [
        RailItem(id: "native.usage", title: AppText("core.usage", "Uso"), symbol: "chart.bar", destination: .usage),
        RailItem(id: "native.settings", title: AppText("core.settings", "Configurações"), symbol: "gearshape", destination: .settings),
    ]

    public static func compose(entries: [RailItem]) -> [RailItem] {
        nativeLeading + entries + nativeTrailing
    }

    public static func compose(descriptors: [ConnectorDescriptor],
                               states: [ConnectorID: ConnectionState],
                               enabled: Set<ConnectorID>,
                               capabilities: [ConnectorID: [Capability: CapabilityStatus]] = [:]) -> [RailItem] {
        var entries: [RailItem] = []
        for descriptor in descriptors where enabled.contains(descriptor.id) {
            guard let state = states[descriptor.id], state.isEstablished else { continue }
            let offline: Bool = if case .offline = state { true } else { false }
            for contribution in descriptor.navigation.contributions {
                if let required = contribution.requiredCapability,
                   case .absent = capabilities[descriptor.id]?[required] {
                    continue
                }
                entries.append(RailItem(
                    id: contribution.id, title: contribution.title, symbol: contribution.symbol,
                    destination: .contributed(connector: descriptor.id, contribution: contribution.id),
                    connectorID: descriptor.id, isOffline: offline, brandMark: contribution.brandMark))
            }
        }
        return compose(entries: entries)
    }

    /// Volta para Agentes quando a rota atual deixou de existir.
    public static func resolve(route: Destination, in items: [RailItem]) -> Destination {
        return items.contains { $0.destination == route } ? route : .agents
    }
}
