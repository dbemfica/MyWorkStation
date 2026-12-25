import Foundation

/// Modelo oferecido por um provedor de agente, com capacidades declarativas.
public struct ModelDescriptor: Hashable, Sendable, Codable, Identifiable {
    public var id: String
    public var providerID: ConnectorID
    public var displayName: String
    public var vendor: String
    public var detail: String?
    /// Níveis de raciocínio suportados (vazio = raciocínio padrão do modelo).
    public var efforts: [String]
    public var defaultEffort: String?
    /// Velocidades suportadas (vazio ou um item = sem escolha).
    public var speeds: [String]
    public var isAvailable: Bool
    public var isDefault: Bool

    public init(id: String, providerID: ConnectorID, displayName: String, vendor: String, detail: String? = nil,
                efforts: [String], defaultEffort: String?, speeds: [String], isAvailable: Bool = true, isDefault: Bool = false) {
        self.id = id
        self.providerID = providerID
        self.displayName = displayName
        self.vendor = vendor
        self.detail = detail
        self.efforts = efforts
        self.defaultEffort = defaultEffort
        self.speeds = speeds
        self.isAvailable = isAvailable
        self.isDefault = isDefault
    }
}

/// Escolha de agente, modelo e opções para o próximo envio de uma sessão.
public struct AgentSelection: Hashable, Sendable, Codable {
    public var providerID: ConnectorID
    public var modelID: String
    public var effort: String?
    public var speed: String?

    public init(providerID: ConnectorID, modelID: String, effort: String? = nil, speed: String? = nil) {
        self.providerID = providerID
        self.modelID = modelID
        self.effort = effort
        self.speed = speed
    }

    public enum Adjustment: Hashable, Sendable {
        case effortRemoved(String)
        case effortChanged(from: String, to: String)
        case speedRemoved(String)
        case speedChanged(from: String, to: String)
    }

    /// Ajusta a seleção às capacidades do modelo, preservando valores compatíveis
    /// e informando cada ajuste (nunca envia seleção incompatível em silêncio).
    public func normalized(for model: ModelDescriptor) -> (selection: AgentSelection, adjustments: [Adjustment]) {
        var result = self
        var adjustments: [Adjustment] = []
        result.modelID = model.id
        result.providerID = model.providerID
        if model.efforts.isEmpty {
            if let effort { adjustments.append(.effortRemoved(effort)) }
            result.effort = nil
        } else if let effort, !model.efforts.contains(effort) {
            let fallback = model.defaultEffort ?? model.efforts[0]
            adjustments.append(.effortChanged(from: effort, to: fallback))
            result.effort = fallback
        } else if effort == nil {
            result.effort = model.defaultEffort
        }
        if model.speeds.count <= 1 {
            if let speed { adjustments.append(.speedRemoved(speed)) }
            result.speed = nil
        } else if let speed, !model.speeds.contains(speed) {
            adjustments.append(.speedChanged(from: speed, to: model.speeds[0]))
            result.speed = model.speeds[0]
        }
        return (result, adjustments)
    }
}

public enum ModelSearch {
    public static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "pt_BR")).lowercased()
    }

    /// Filtra por nome, fornecedor e ID, sem diferenciar maiúsculas ou acentos.
    /// Todas as palavras da busca precisam estar presentes.
    public static func filter(_ models: [ModelDescriptor], query: String) -> [ModelDescriptor] {
        let words = normalize(query).split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return models }
        return models.filter { model in
            let haystack = normalize([model.displayName, model.vendor, model.id, model.detail ?? ""].joined(separator: " "))
            return words.allSatisfy { haystack.contains($0) }
        }
    }
}
