import Foundation

/// Skill encontrado em disco ou anunciado pelo agente.
public struct SkillInfo: Hashable, Sendable, Codable, Identifiable {
    public var id: String { path.isEmpty ? "agent:\(name)" : path }
    public var name: String
    public var description: String
    /// Caminho do `SKILL.md`; vazio quando o skill só é conhecido pelo nome que o agente anuncia.
    public var path: String
    /// Origem legível (ex.: "Claude · usuário", "Codex · projeto", "Agente").
    public var source: String

    public init(name: String, description: String, path: String, source: String) {
        self.name = name
        self.description = description
        self.path = path
        self.source = source
    }

    /// Nome seguro para virar pasta: letras, números, `-`, `_`, `.` e `:` (sem `..`).
    public static func isValidName(_ name: String) -> Bool {
        guard !name.isEmpty, name.count <= 64, !name.contains(".."), !name.hasPrefix(".") else { return false }
        return name.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.:".unicodeScalars.contains($0) }
    }
}

/// `SKILL.md`: cabeçalho YAML opcional (`name`, `description`) e o corpo em Markdown.
public struct SkillDocument: Hashable, Sendable {
    public var name: String?
    public var description: String?
    /// Corpo sem o cabeçalho, sem linhas vazias nas pontas.
    public var body: String

    public init(text: String) {
        let lines = text.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        guard lines.first?.trimmingCharacters(in: .whitespaces) == "---",
              let end = lines.dropFirst().firstIndex(where: { $0.trimmingCharacters(in: .whitespaces) == "---" }) else {
            body = text.trimmingCharacters(in: .whitespacesAndNewlines)
            return
        }
        let fields = Self.parseFields(Array(lines[1..<end]))
        name = fields["name"]
        description = fields["description"]
        body = lines[(end + 1)...].joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Monta um `SKILL.md` com cabeçalho.
    public static func render(name: String, description: String, body: String) -> String {
        "---\nname: \(name)\ndescription: \(quoted(description))\n---\n\n\(body.trimmingCharacters(in: .whitespacesAndNewlines))\n"
    }

    private static func quoted(_ value: String) -> String {
        let escaped = value.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "\"", with: "\\\"")
            .replacingOccurrences(of: "\n", with: " ")
        return "\"\(escaped)\""
    }

    /// Subconjunto de YAML suficiente para o cabeçalho: `chave: valor`, aspas e blocos `>`/`|`.
    private static func parseFields(_ lines: [String]) -> [String: String] {
        var fields: [String: String] = [:]
        var i = 0
        while i < lines.count {
            let line = lines[i]
            i += 1
            guard !line.hasPrefix(" "), !line.hasPrefix("\t"), let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces)
            var value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            if value == ">" || value == "|" || value == ">-" || value == "|-" {
                var block: [String] = []
                while i < lines.count, lines[i].hasPrefix(" ") || lines[i].hasPrefix("\t") || lines[i].isEmpty {
                    block.append(lines[i].trimmingCharacters(in: .whitespaces))
                    i += 1
                }
                value = block.filter { !$0.isEmpty }.joined(separator: value.hasPrefix(">") ? " " : "\n")
            } else if value.count >= 2, let first = value.first, first == "\"" || first == "'", value.last == first {
                value = String(value.dropFirst().dropLast())
                if first == "\"" { value = value.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\\\", with: "\\") }
            }
            fields[key] = value
        }
        return fields
    }
}

/// Objetivo de `/goal`: o agente continua entre turnos até cumprir o critério.
public struct SessionGoal: Hashable, Sendable, Codable {
    public enum Status: String, Hashable, Sendable, Codable {
        case active, paused, blocked, limited, complete

        /// Rótulo no meio de uma frase.
        public var inlineLabel: AppText {
            switch self {
            case .active: AppText("goal.inlineActive", "ativo")
            case .paused: AppText("goal.inlinePaused", "pausado")
            case .blocked: AppText("goal.inlineBlocked", "bloqueado")
            case .limited: AppText("goal.inlineLimited", "limite atingido")
            case .complete: AppText("goal.inlineComplete", "cumprido")
            }
        }

        public var label: AppText {
            switch self {
            case .active: AppText("domain.active", "Ativo")
            case .paused: AppText("domain.paused", "Pausado")
            case .blocked: AppText("domain.blocked", "Bloqueado")
            case .limited: AppText("domain.limitReached", "Limite atingido")
            case .complete: AppText("domain.achieved", "Cumprido")
            }
        }
    }

    public var objective: String
    public var status: Status

    public init(objective: String, status: Status) {
        self.objective = objective
        self.status = status
    }
}

/// Servidor MCP configurado numa CLI. Guarda só os nomes das variáveis secretas, nunca os valores.
public struct MCPServerInfo: Hashable, Sendable, Codable, Identifiable {
    public var id: String { "\(scope):\(name)" }
    public var name: String
    /// Resumo do transporte (ex.: "stdio · npx -y pacote", "http · https://…").
    public var transport: String
    /// "usuário" ou "projeto".
    public var scope: String
    /// Chaves de ambiente e cabeçalhos que guardam segredos.
    public var secretKeys: [String]

    public init(name: String, transport: String, scope: String, secretKeys: [String]) {
        self.name = name
        self.transport = transport
        self.scope = scope
        self.secretKeys = secretKeys
    }
}
