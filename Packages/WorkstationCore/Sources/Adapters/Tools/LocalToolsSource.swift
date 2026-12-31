import Foundation
import Domain
import Application

/// Lê skills e servidores MCP dos arquivos oficiais das CLIs. Só grava skills,
/// e só quando o app pede por ação do usuário. Servidores MCP são lidos sem os valores secretos.
public struct LocalToolsSource: LocalToolsPort {
    private let home: URL
    /// Pasta da conta adicional e o agente dela; os demais agentes continuam na pasta do usuário.
    private var account: (provider: ConnectorID, folder: URL)?

    public init(home: URL = FileManager.default.homeDirectoryForCurrentUser) {
        self.home = home
    }

    public func scoped(to folder: String, provider: ConnectorID) -> any LocalToolsPort {
        var copy = self
        // O OpenCode divide só dados e estado: skills e MCP seguem na configuração do usuário.
        if Self.profileFolders[provider] != nil { copy.account = (provider, URL(fileURLWithPath: folder)) }
        return copy
    }

    /// Pasta de cada CLI que a conta substitui.
    private static let profileFolders: [ConnectorID: String] = [claude: ".claude", codex: ".codex", copilot: ".copilot"]

    /// Caminho do usuário, trocado pela pasta da conta quando faz parte dela.
    private func user(_ path: String, _ provider: ConnectorID) -> URL {
        guard let account, account.provider == provider, let profile = Self.profileFolders[provider] else { return home.appendingPathComponent(path) }
        // O Claude guarda `.claude.json` ao lado da pasta padrão, mas dentro da pasta de uma conta.
        if provider == Self.claude, path == ".claude.json" { return account.folder.appendingPathComponent(path) }
        guard path.hasPrefix(profile + "/") else { return home.appendingPathComponent(path) }
        return account.folder.appendingPathComponent(String(path.dropFirst(profile.count + 1)))
    }

    private struct Root {
        let url: URL
        let source: String
    }

    /// Pastas de skills que cada CLI lê, na ordem de prioridade. A primeira do usuário recebe os skills novos.
    private struct Layout {
        let name: String
        let project: [String]
        let user: [String]
        let mcpCommand: String
    }

    private static let claude = ConnectorID("claude-code")
    private static let codex = ConnectorID("codex")
    private static let copilot = ConnectorID("github-copilot")
    private static let antigravity = ConnectorID("antigravity")
    private static let openCode = ConnectorID("opencode")

    private static let layouts: [ConnectorID: Layout] = [
        claude: Layout(name: "Claude", project: [".claude/skills"], user: [".claude/skills"], mcpCommand: "claude mcp"),
        codex: Layout(name: "Codex", project: [".agents/skills", ".codex/skills"], user: [".codex/skills", ".agents/skills"],
                      mcpCommand: "codex mcp"),
        copilot: Layout(name: "Copilot", project: [".github/skills", ".agents/skills", ".claude/skills"],
                        user: [".copilot/skills", ".agents/skills"], mcpCommand: "copilot mcp"),
        antigravity: Layout(name: "Antigravity", project: [".agents/skills"], user: [".gemini/config/skills", ".agents/skills"],
                            mcpCommand: "agy mcp"),
        openCode: Layout(name: "OpenCode", project: [".opencode/skills", ".claude/skills", ".agents/skills"],
                         user: [".config/opencode/skills", ".claude/skills", ".agents/skills"], mcpCommand: "opencode mcp"),
    ]

    public func support(provider: ConnectorID) -> LocalToolsSupport? {
        Self.layouts[provider].map { layout in
            guard let account, account.provider == provider else {
                return LocalToolsSupport(skillsFolder: layout.user[0], mcpCommand: layout.mcpCommand)
            }
            let variables = AgentProfile.environment(provider, folder: account.folder.path).sorted { $0.key < $1.key }
                .map { "\($0.key)=\"\($0.value)\" " }.joined()
            return LocalToolsSupport(skillsFolder: user(layout.user[0], provider).path, mcpCommand: variables + layout.mcpCommand)
        }
    }

    private func roots(_ provider: ConnectorID, workingDirectory: String?) -> [Root] {
        guard let layout = Self.layouts[provider] else { return [] }
        let project = workingDirectory.map { URL(fileURLWithPath: $0) }
        return layout.project.compactMap { path in
            project.map { Root(url: $0.appendingPathComponent(path), source: "\(layout.name) · projeto") }
        } + layout.user.map { Root(url: user($0, provider), source: "\(layout.name) · usuário") }
    }

    // MARK: Skills

    public func skills(provider: ConnectorID, workingDirectory: String?) async -> [SkillInfo] {
        let fm = FileManager.default
        var seen = Set<String>()
        var found: [SkillInfo] = []
        for root in roots(provider, workingDirectory: workingDirectory) {
            guard let entries = try? fm.contentsOfDirectory(at: root.url, includingPropertiesForKeys: nil) else { continue }
            for folder in entries.sorted(by: { $0.lastPathComponent < $1.lastPathComponent }) {
                let file = folder.appendingPathComponent("SKILL.md")
                guard let text = try? String(contentsOf: file, encoding: .utf8) else { continue }
                let doc = SkillDocument(text: text)
                let name = doc.name ?? folder.lastPathComponent
                // O primeiro encontrado vence: o do projeto tem prioridade sobre o do usuário.
                guard seen.insert(name).inserted else { continue }
                found.append(SkillInfo(name: name, description: doc.description ?? "", path: file.path, source: root.source))
            }
        }
        return found.sorted { $0.name < $1.name }
    }

    public func content(of skill: SkillInfo) async -> String? {
        guard !skill.path.isEmpty, let text = try? String(contentsOfFile: skill.path, encoding: .utf8) else { return nil }
        return SkillDocument(text: text).body
    }

    public func install(provider: ConnectorID, name: String, description: String, body: String) async throws -> SkillInfo {
        guard SkillInfo.isValidName(name), !name.contains(":") else {
            throw NormalizedError(code: "skill-name", message: AppText("adapters.invalidSkillName", "Nome de skill inválido."),
                                  recovery: AppText("adapters.useLettersNumbersHyphensOrUnderscores", "Use letras, números, hífen ou sublinhado."))
        }
        guard let layout = Self.layouts[provider] else {
            throw NormalizedError(code: "skill-provider", message: AppText("adapters.thisAgentDoesntHaveASkills", "Este agente não tem pasta de skills."))
        }
        let folder = user(layout.user[0], provider).appendingPathComponent(name)
        let file = folder.appendingPathComponent("SKILL.md")
        let fm = FileManager.default
        guard !fm.fileExists(atPath: folder.path) else {
            throw NormalizedError(code: "skill-exists", message: AppText("adapters.aSkillNamedNameAlreadyExists", "Já existe um skill chamado \(name).", name))
        }
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try SkillDocument.render(name: name, description: description, body: body).write(to: file, atomically: true, encoding: .utf8)
        } catch {
            throw NormalizedError(code: "skill-write", message: AppText("adapters.couldntSaveTheSkill", "Não foi possível gravar o skill."), recovery: .diagnostic(error.localizedDescription))
        }
        return SkillInfo(name: name, description: description, path: file.path, source: "\(layout.name) · usuário")
    }

    public func remove(_ skill: SkillInfo) async throws {
        let file = URL(fileURLWithPath: skill.path).standardizedFileURL
        let folder = file.deletingLastPathComponent()
        let parent = folder.deletingLastPathComponent().path
        let userRoots = Self.layouts.keys.flatMap { roots($0, workingDirectory: nil) }.map { $0.url.standardizedFileURL.path }
        let known = userRoots.contains(parent) || Self.layouts.values.flatMap(\.project).contains { parent.hasSuffix("/" + $0) }
        guard file.lastPathComponent == "SKILL.md", known else {
            throw NormalizedError(code: "skill-path", message: AppText("adapters.thisFileIsntInAKnown", "Este arquivo não está numa pasta de skills conhecida."))
        }
        do {
            try FileManager.default.removeItem(at: folder)
        } catch {
            throw NormalizedError(code: "skill-remove", message: AppText("adapters.couldntRemoveTheSkill", "Não foi possível remover o skill."), recovery: .diagnostic(error.localizedDescription))
        }
    }

    // MARK: Servidores MCP

    public func mcpServers(provider: ConnectorID, workingDirectory: String?) async -> [MCPServerInfo] {
        switch provider {
        case Self.claude: claudeServers(workingDirectory: workingDirectory)
        case Self.codex: codexServers()
        case Self.copilot: copilotServers(workingDirectory: workingDirectory)
        case Self.antigravity: Self.servers(Self.config(home.appendingPathComponent(".gemini/config/mcp_config.json"))?["mcpServers"], scope: "usuário")
        case Self.openCode: openCodeServers(workingDirectory: workingDirectory)
        default: []
        }
    }

    /// Os arquivos aceitam comentários e vírgula no fim da lista; vazio ou inválido vale como ausente.
    private static func config(_ url: URL) -> JSONValue? {
        let decoder = JSONDecoder()
        decoder.allowsJSON5 = true
        return (try? Data(contentsOf: url)).flatMap { try? decoder.decode(JSONValue.self, from: $0) }
    }

    private static func servers(_ value: JSONValue?, scope: String) -> [MCPServerInfo] {
        guard case .object(let entries)? = value else { return [] }
        return entries.keys.sorted().map { name in
            let config = entries[name] ?? .null
            let secrets = ["env", "environment", "headers"].flatMap { config[$0]?.objectKeys ?? [] }
            // O OpenCode junta o programa e os argumentos numa lista.
            let list = config["command"]?.array?.compactMap(\.string) ?? []
            let remote = config["type"]?.string.flatMap { $0 == "remote" ? nil : $0 }
            let transport = transport(url: config["url"]?.string ?? config["serverUrl"]?.string, type: remote,
                                      command: config["command"]?.string ?? list.first,
                                      args: config["args"]?.array?.compactMap(\.string) ?? Array(list.dropFirst()))
            let disabled = config["enabled"]?.bool == false || config["disabled"]?.bool == true
            return MCPServerInfo(name: name, transport: disabled ? transport + " · desativado" : transport,
                                 scope: scope, secretKeys: secrets.sorted())
        }
    }

    /// Junta as definições; a repetida mais à frente vence e fica na posição da última.
    private static func merge(_ lists: [[MCPServerInfo]]) -> [MCPServerInfo] {
        lists.reduce(into: []) { result, list in
            let names = Set(list.map(\.name))
            result.removeAll { names.contains($0.name) }
            result += list
        }
    }

    private func claudeServers(workingDirectory: String?) -> [MCPServerInfo] {
        let config = Self.config(user(".claude.json", Self.claude))
        var result = Self.servers(config?["mcpServers"], scope: "usuário")
        if let cwd = workingDirectory {
            result += Self.servers(config?["projects"]?[cwd]?["mcpServers"], scope: "projeto")
            let known = Set(result.map(\.name))
            result += Self.servers(Self.config(URL(fileURLWithPath: cwd).appendingPathComponent(".mcp.json"))?["mcpServers"], scope: "projeto")
                .filter { !known.contains($0.name) }
        }
        return result
    }

    private func copilotServers(workingDirectory: String?) -> [MCPServerInfo] {
        let user = Self.servers(Self.config(user(".copilot/mcp-config.json", Self.copilot))?["mcpServers"], scope: "usuário")
        guard let project = workingDirectory.map({ URL(fileURLWithPath: $0) }) else { return user }
        // O `.github/mcp.json` só vale na pasta que não tem `.mcp.json`.
        let main = project.appendingPathComponent(".mcp.json")
        let file = FileManager.default.fileExists(atPath: main.path) ? main : project.appendingPathComponent(".github/mcp.json")
        return Self.merge([user, Self.servers(Self.config(file)?["mcpServers"], scope: "projeto")])
    }

    private func openCodeServers(workingDirectory: String?) -> [MCPServerInfo] {
        func read(_ folder: URL, scope: String) -> [[MCPServerInfo]] {
            ["opencode.json", "opencode.jsonc"].map { file in
                let mcp = Self.config(folder.appendingPathComponent(file))?["mcp"]
                // Formato novo: `mcp.servers.<nome>`. No antigo, `mcp.<nome>`, cada servidor tem `type`.
                if let servers = mcp?["servers"], servers["type"]?.string == nil { return Self.servers(servers, scope: scope) }
                return Self.servers(mcp, scope: scope)
            }
        }
        var lists = read(home.appendingPathComponent(".config/opencode"), scope: "usuário")
        if let project = workingDirectory.map({ URL(fileURLWithPath: $0) }) {
            lists += read(project, scope: "projeto") + read(project.appendingPathComponent(".opencode"), scope: "projeto")
        }
        return Self.merge(lists)
    }

    private func codexServers() -> [MCPServerInfo] {
        guard let text = try? String(contentsOf: user(".codex/config.toml", Self.codex), encoding: .utf8) else { return [] }
        struct Entry { var url: String?; var command: String?; var args: [String] = []; var secrets: [String] = [] }
        var entries: [String: Entry] = [:]
        var order: [String] = []
        var current: (name: String, sub: String?)?
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty, !line.hasPrefix("#") else { continue }
            if line.hasPrefix("[") {
                let header = line.trimmingCharacters(in: CharacterSet(charactersIn: "[] "))
                let parts = header.split(separator: ".").map(String.init)
                if parts.first == "mcp_servers", parts.count >= 2 {
                    let name = parts[1].trimmingCharacters(in: CharacterSet(charactersIn: "\""))
                    if entries[name] == nil { entries[name] = Entry(); order.append(name) }
                    current = (name, parts.count > 2 ? parts[2] : nil)
                } else {
                    current = nil
                }
                continue
            }
            guard let (name, sub) = current, let eq = line.firstIndex(of: "=") else { continue }
            let key = line[..<eq].trimmingCharacters(in: .whitespaces).trimmingCharacters(in: CharacterSet(charactersIn: "\""))
            let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
            if let sub {
                if sub == "env" || sub == "http_headers" { entries[name]?.secrets.append(key) }
                continue
            }
            switch key {
            case "url": entries[name]?.url = Self.tomlString(value)
            case "command": entries[name]?.command = Self.tomlString(value)
            case "args": entries[name]?.args = Self.tomlArray(value)
            case "env", "http_headers": entries[name]?.secrets += Self.inlineTableKeys(value)
            default: break
            }
        }
        return order.compactMap { name in
            guard let e = entries[name] else { return nil }
            return MCPServerInfo(name: name, transport: Self.transport(url: e.url, type: nil, command: e.command, args: e.args),
                                 scope: "usuário", secretKeys: e.secrets.sorted())
        }
    }

    static func transport(url: String?, type: String?, command: String?, args: [String]) -> String {
        // URLs e argumentos podem carregar segredos fora dos campos de credencial.
        if let url {
            guard let parts = URLComponents(string: url),
                  let scheme = parts.scheme?.lowercased(), ["http", "https"].contains(scheme),
                  let host = parts.host, !host.isEmpty else { return "http · [oculto]" }
            let port = parts.port.map { ":\($0)" } ?? ""
            let path = parts.percentEncodedPath
            let visible = ["", "/", "/mcp", "/sse"].contains(path) || path.wholeMatch(of: /\/[a-zA-Z]/) != nil
            let kind = type == "sse" ? "sse" : "http"
            return "\(kind) · \(scheme)://\(host)\(port)\(visible ? path : "/…")"
        }
        if let command {
            guard !command.contains(where: \.isWhitespace), !command.contains("://") else { return "stdio · [oculto]" }
            let name = (command as NSString).lastPathComponent
            guard name.wholeMatch(of: /[a-zA-Z0-9._-]+/) != nil else { return "stdio · [oculto]" }
            var label = "stdio · " + name
            var shown = 0
            if name == "npx", args.count >= 2, args[0] == "-y",
               args[1].wholeMatch(of: /(?:@[\w.-]+\/)?[\w.-]+/) != nil {
                label += " -y " + args[1]
                shown = 2
            }
            return DiagnosticRedactor.redact(label) + (args.count > shown ? " …" : "")
        }
        return "desconhecido"
    }

    private static func tomlString(_ value: String) -> String? {
        guard value.count >= 2, let q = value.first, q == "\"" || q == "'" else { return nil }
        guard let end = value.dropFirst().firstIndex(of: q) else { return nil }
        return String(value[value.index(after: value.startIndex)..<end])
    }

    private static func tomlArray(_ value: String) -> [String] {
        guard value.hasPrefix("["), value.hasSuffix("]") else { return [] }
        return value.dropFirst().dropLast().split(separator: ",").compactMap {
            tomlString($0.trimmingCharacters(in: .whitespaces))
        }
    }

    private static func inlineTableKeys(_ value: String) -> [String] {
        guard value.hasPrefix("{"), value.hasSuffix("}") else { return [] }
        return value.dropFirst().dropLast().split(separator: ",").compactMap { pair in
            pair.split(separator: "=").first.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "\" ")) }
        }.filter { !$0.isEmpty }
    }
}

extension JSONValue {
    var objectKeys: [String]? {
        if case .object(let o) = self { return Array(o.keys) }
        return nil
    }
}
