/// Destino de navegação do trilho. Os destinos nativos existem com zero conectores.
public enum Destination: Hashable, Sendable, Codable {
    /// Resumo do trabalho da pessoa em todas as origens conectadas.
    case dashboard
    case agents
    case inbox
    case git
    case settings
    /// Uso de tokens, custo e limites da assinatura (destino nativo, aberto por ⌘U).
    case usage
    /// Destino contribuído por um conector, identificado pela contribuição.
    case contributed(connector: ConnectorID, contribution: String)
}
