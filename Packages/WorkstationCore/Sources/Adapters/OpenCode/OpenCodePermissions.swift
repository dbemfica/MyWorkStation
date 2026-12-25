import Foundation
import Domain

/// Regras de aprovação do OpenCode para os turnos do app. A política base dele libera tudo, então o app
/// injeta as suas só no processo que abre, sem gravar nada na configuração do usuário.
enum OpenCodePermissions {
    /// Configuração embutida, lida só pelo processo que a recebe e aplicada depois dos arquivos.
    static let variable = "OPENCODE_CONFIG_CONTENT"
    /// Lista as configurações em vigor na pasta. `--standalone` não deixa o serviço dele ligado.
    static let sourcesCommand = ["debug", "config", "--standalone"]

    /// Agente só do app que nega toda ação, o que tira as ferramentas do modelo. O agente que dá título às
    /// sessões fica desligado para não fazer outra chamada.
    static let textOnly: [String: String] = {
        let deny: JSONValue = [["action": "*", "resource": "*", "effect": "deny"]]
        let agent = "workstation-texto"
        let config: JSONValue = [
            "default_agent": .string(agent), "permissions": deny,
            "agents": .object([agent: ["mode": "primary", "description": "Textos curtos do My Workstation", "permissions": deny],
                               "title": ["disabled": true]]),
        ]
        return (try? config.data()).map { [variable: String(decoding: $0, as: UTF8.self)] } ?? [:]
    }()

    private struct Rule {
        let action: String
        let resource: String
        let effect: String

        var json: JSONValue { ["action": .string(action), "resource": .string(resource), "effect": .string(effect)] }
    }

    /// `sources` é a saída de `sourcesCommand`. Em Acesso total não há o que injetar: `nil`.
    /// Ao planejar, a edição é negada: as regras do app valem depois das do agente `plan` e desfariam a proibição dele.
    static func content(mode: PermissionMode, planning: Bool = false, sources: String?, home: String) -> String? {
        guard mode != .fullAccess else { return nil }
        let documents = (sources.flatMap { try? JSONValue.parse(Data($0.utf8)) }?.array ?? []).filter { $0["info"] != nil }

        var gated = ["shell"]
        if mode != .acceptEdits { gated.append("edit") }
        let servers = Set(documents.flatMap { Array(($0["info"]?["mcp"]?["servers"]?.objectValues ?? [:]).keys) })
        // Ferramentas de MCP se chamam `<servidor>_<ferramenta>`, com `_` no lugar de outros caracteres.
        gated += servers.sorted().map { $0.replacing(/[^A-Za-z0-9_-]/, with: "_") + "_*" }

        // Vale a última regra: as do app vêm primeiro e as do usuário são repetidas depois.
        let asks = gated.map { Rule(action: $0, resource: "*", effect: "ask") }
        func rules(_ list: (JSONValue) -> JSONValue?) -> [Rule] {
            documents.flatMap { document -> [Rule] in
                let isGlobal = document["path"]?.string?.hasPrefix(home + "/.config/opencode/") == true
                return (list(document["info"] ?? .null)?.array ?? []).compactMap { rule($0, isGlobal: isGlobal, gated: gated) }
            }
        }
        let general = asks + rules { $0["permissions"] }
        var result: [String: JSONValue] = ["permissions": .array(general.map(\.json))]

        // As regras de um agente valem depois das gerais.
        var agents: [String: JSONValue] = [:]
        for name in Set(documents.flatMap { Array(($0["info"]?["agents"]?.objectValues ?? [:]).keys) }) {
            let own = rules { $0["agents"]?[name]?["permissions"] }
            if !own.isEmpty { agents[name] = ["permissions": .array((general + own).map(\.json))] }
        }
        if planning {
            let own = rules { $0["agents"]?["plan"]?["permissions"] }
            agents["plan"] = ["permissions": .array((general + own + [Rule(action: "edit", resource: "*", effect: "deny")]).map(\.json))]
        }
        if !agents.isEmpty { result["agents"] = .object(agents) }
        return (try? JSONValue.object(result).data()).map { String(decoding: $0, as: UTF8.self) }
    }

    /// O usuário pode liberar ações na configuração global. Um projeto só pode restringir: o que ele libera volta
    /// a pedir aprovação, e uma liberação genérica (`*`) é ignorada.
    private static func rule(_ value: JSONValue, isGlobal: Bool, gated: [String]) -> Rule? {
        guard let action = value["action"]?.string, let resource = value["resource"]?.string,
              let effect = value["effect"]?.string else { return nil }
        guard !isGlobal, effect == "allow" else { return Rule(action: action, resource: resource, effect: effect) }
        if action.contains(where: { "*?".contains($0) }) { return nil }
        let asks = gated.contains { $0 == action || ($0.hasSuffix("_*") && action.hasPrefix($0.dropLast())) }
        return Rule(action: action, resource: resource, effect: asks ? "ask" : effect)
    }
}
