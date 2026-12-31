import Foundation
import Domain

/// Capacidade conhecida de um conector. Cada uma corresponde a uma porta específica.
public struct Capability: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(_ rawValue: String) { self.rawValue = rawValue }
    public var description: String { rawValue }

    public static let agentRuntime = Capability("agent-runtime")
    public static let workItems = Capability("work-items")
    public static let repositories = Capability("repositories")
    public static let pullRequests = Capability("pull-requests")
    public static let automations = Capability("automations")
    public static let messaging = Capability("messaging")
    public static let notifications = Capability("notifications")
}

/// Disponibilidade real de uma capacidade: ausente é diferente de disponível que falhou.
public enum CapabilityStatus: Hashable, Sendable {
    case absent(reason: AppText?)
    case available
    case failed(NormalizedError)

    public static var absent: CapabilityStatus { .absent(reason: nil) }
}

/// Entrada declarada por um conector no trilho. O trilho mostra só o ícone;
/// o título serve para tooltip e VoiceOver.
public struct RailContribution: Hashable, Sendable {
    public let id: String
    public let title: AppText
    public let symbol: String
    public let requiredCapability: Capability?
    /// Nome de um ativo de marca (logo do provedor). Quando presente, o trilho o usa no lugar do símbolo.
    public let brandMark: String?

    public init(id: String, title: AppText, symbol: String, requiredCapability: Capability? = nil, brandMark: String? = nil) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.requiredCapability = requiredCapability
        self.brandMark = brandMark
    }
}

public enum RailPlacement: Hashable, Sendable {
    /// O conector declara explicitamente que não tem entrada no trilho.
    case none
    case contributions([RailContribution])

    public var contributions: [RailContribution] {
        if case .contributions(let list) = self { return list }
        return []
    }
}

public enum ConnectorKind: String, Hashable, Sendable { case agent, service }

public struct ConnectorDescriptor: Hashable, Sendable, Identifiable {
    public let id: ConnectorID
    public let displayName: String
    public let kind: ConnectorKind
    public let summary: AppText
    public let navigation: RailPlacement
    public let declaredCapabilities: [Capability]
    /// Conectores simulados são sempre identificados como tais na interface.
    public let isSimulated: Bool

    public init(id: ConnectorID, displayName: String, kind: ConnectorKind = .service, summary: AppText = .verbatim(""),
                navigation: RailPlacement, declaredCapabilities: [Capability] = [], isSimulated: Bool = false) {
        self.id = id
        self.displayName = displayName
        self.kind = kind
        self.summary = summary
        self.navigation = navigation
        self.declaredCapabilities = declaredCapabilities
        self.isSimulated = isSimulated
    }
}

public struct ConnectionDetails: Hashable, Sendable {
    public var account: String?
    /// Quem está conectado, sem plano nem outros dados que mudam na mesma conta; `nil` se o agente não informa.
    public var identity: String?
    public var host: String?
    public var organization: String?
    public var project: String?
    public var toolPath: String?
    public var toolVersion: String?
    public var lastChecked: Date

    public init(account: String? = nil, identity: String? = nil, host: String? = nil, organization: String? = nil, project: String? = nil,
                toolPath: String? = nil, toolVersion: String? = nil, lastChecked: Date = Date()) {
        self.account = account
        self.identity = identity
        self.host = host
        self.organization = organization
        self.project = project
        self.toolPath = toolPath
        self.toolVersion = toolVersion
        self.lastChecked = lastChecked
    }
}

/// Estado normalizado de conexão, sem credenciais.
public enum ConnectionState: Hashable, Sendable {
    case disconnected
    case checking
    case toolMissing(tool: String)
    case incompatibleVersion(found: String, required: AppText)
    case loginRequired
    case sessionExpired
    case insufficientPermission(AppText)
    case offline(lastSync: Date?)
    case unavailable(reason: AppText)
    case error(NormalizedError)
    case ready(ConnectionDetails)

    /// Conexão estabelecida (pronta ou temporariamente offline).
    public var isEstablished: Bool {
        switch self {
        case .ready, .offline: true
        default: false
        }
    }

    public var details: ConnectionDetails? {
        if case .ready(let details) = self { return details }
        return nil
    }
}

public enum ConnectorAction: String, Hashable, Sendable, CaseIterable {
    case connect, testConnection, reconnect, disconnect
}

extension ConnectionState {
    /// Ações oferecidas em Configurações conforme o estado.
    public var availableActions: [ConnectorAction] {
        switch self {
        case .ready, .offline: [.testConnection, .reconnect, .disconnect]
        case .sessionExpired, .insufficientPermission: [.reconnect, .testConnection, .disconnect]
        case .loginRequired: [.connect, .testConnection]
        case .disconnected, .error: [.connect, .testConnection]
        case .toolMissing, .incompatibleVersion: [.testConnection]
        case .unavailable: []
        case .checking: []
        }
    }
}

/// Protocolo base implementado por toda integração (agentes, Azure DevOps, GitHub, Teams e futuras).
/// Operações específicas ficam em portas (`AgentRuntimePort`, `WorkItemsPort`…), de modo que cada
/// implementação fornece apenas as capacidades que possui.
public protocol WorkstationConnector: AnyObject, Sendable {
    var descriptor: ConnectorDescriptor { get }
    /// Descoberta ou verificação de pré-requisitos (executável, versão, configuração).
    func checkPrerequisites() async -> ConnectionState
    /// Leitura do estado atual sem efeitos colaterais.
    func currentState() async -> ConnectionState
    /// Só o login, lido antes de cada turno e ao voltar ao primeiro plano. Um conector cujo `currentState` faz mais que isso oferece aqui uma leitura mais leve.
    func loginState() async -> ConnectionState
    /// Conexão pelo fluxo oficial permitido. Credenciais informadas pela pessoa entram só por `ConnectorSecretsConfigurable`.
    func connect() async -> ConnectionState
    func testConnection() async -> ConnectionState
    func reconnect() async -> ConnectionState
    /// Desconectar do My Workstation: encerra sincronização e operações locais,
    /// sem fazer logout na ferramenta compartilhada.
    func disconnect() async -> ConnectionState
    /// Disponibilidade real das capacidades conforme versão, conta e permissões.
    func capabilities() async -> [Capability: CapabilityStatus]
}

extension WorkstationConnector {
    public func reconnect() async -> ConnectionState { await connect() }
    public func loginState() async -> ConnectionState { await currentState() }
    public func port<P>(_ type: P.Type) -> P? { self as? P }
}

public enum ContractViolation: Error, Hashable {
    case duplicateConnectorID(ConnectorID)
    case duplicateContributionID(String)
    case missingDisplayName(ConnectorID)
    case missingContributionTitle(String)
    case missingContributionSymbol(String)
}

/// Registro dos conectores, validado no ponto de composição do app.
public struct ConnectorRegistry: Sendable {
    public let connectors: [any WorkstationConnector]

    public init(_ connectors: [any WorkstationConnector]) throws(ContractViolation) {
        var ids = Set<ConnectorID>()
        var contributionIDs = Set<String>()
        for connector in connectors {
            let d = connector.descriptor
            guard ids.insert(d.id).inserted else { throw .duplicateConnectorID(d.id) }
            guard !d.displayName.trimmingCharacters(in: .whitespaces).isEmpty else { throw .missingDisplayName(d.id) }
            for c in d.navigation.contributions {
                guard contributionIDs.insert(c.id).inserted else { throw .duplicateContributionID(c.id) }
                guard !c.title.source.trimmingCharacters(in: .whitespaces).isEmpty else { throw .missingContributionTitle(c.id) }
                guard !c.symbol.isEmpty else { throw .missingContributionSymbol(c.id) }
            }
        }
        self.connectors = connectors
    }

    public var descriptors: [ConnectorDescriptor] { connectors.map(\.descriptor) }

    public func connector(_ id: ConnectorID) -> (any WorkstationConnector)? {
        connectors.first { $0.descriptor.id == id }
    }
}
