import Foundation
import Domain
import Application

/// Traduz as ações, o raciocínio e o plano de um turno ACP. As CLIs repetem o estado inteiro a cada aviso;
/// aqui só sai o que mudou.
struct ACPActivityTracker {
    let runID: RunID
    let workingDirectory: String?

    /// Campos já informados de cada ação: os avisos são parciais.
    private var fields: [String: [String: JSONValue]] = [:]
    private var items: [String: ActivityItem] = [:]
    private var declined: Set<String> = []
    private var thoughtID: String?
    private var thoughts = 0

    init(runID: RunID, workingDirectory: String?) {
        self.runID = runID
        self.workingDirectory = workingDirectory
    }

    /// A pessoa recusou a ação: a falha que a CLI informa depois é a recusa.
    mutating func decline(_ toolID: String) { declined.insert(toolID) }

    /// Alguma ação ainda não terminou.
    var isBusy: Bool { items.values.contains { $0.state == .running } }

    /// O que já se sabe da ação, com o que este aviso acrescenta.
    func known(_ tool: JSONValue) -> JSONValue {
        let new = (tool.objectValues ?? [:]).filter { !$0.value.isNull }
        return .object((tool["toolCallId"]?.string.flatMap { fields[$0] } ?? [:]).merging(new) { $1 })
    }

    // MARK: Raciocínio e plano

    mutating func thought(_ text: String) -> [AgentEvent] {
        var events: [AgentEvent] = []
        let id = thoughtID ?? {
            thoughts += 1
            return "\(runID.rawValue)-thought-\(thoughts)"
        }()
        if thoughtID == nil {
            thoughtID = id
            events.append(.activityStarted(ActivityItem(id: id, runID: runID, kind: .reasoning, title: AppText("adapters.reasoning", "Raciocínio"))))
        }
        return events + [.activityUpdated(ActivityUpdate(id: id, outputDelta: text))]
    }

    /// O raciocínio não tem aviso de fim: ele termina quando chega outra coisa.
    mutating func closeThought() -> [AgentEvent] {
        guard let id = thoughtID else { return [] }
        thoughtID = nil
        return [.activityCompleted(ActivityUpdate(id: id, state: .completed))]
    }

    func plan(_ update: JSONValue) -> AgentEvent {
        let steps = (update["entries"]?.array ?? []).compactMap { entry -> AgentPlan.Step? in
            guard let text = entry["content"]?.string else { return nil }
            let status: AgentPlan.Step.Status = switch entry["status"]?.string {
            case "completed": .completed
            case "in_progress": .inProgress
            default: .pending
            }
            return AgentPlan.Step(text: text, status: status)
        }
        return .planUpdated(AgentPlan(steps: steps, runID: runID))
    }

    // MARK: Ações

    /// `tool_call` e `tool_call_update` têm o mesmo formato; o segundo só traz o que mudou.
    mutating func tool(_ update: JSONValue) -> [AgentEvent] {
        guard let id = update["toolCallId"]?.string, let new = update.objectValues else { return [] }
        let merged = (fields[id] ?? [:]).merging(new.filter { !$0.value.isNull }) { $1 }
        fields[id] = merged
        let item = item(id, .object(merged))
        let previous = items[id]
        items[id] = item
        if item.state != .running {
            // Os textos inteiros do arquivo já viraram diff.
            for key in ["content", "rawOutput"] { fields[id]?[key] = nil }
        }

        var events: [AgentEvent] = []
        if previous?.kind != item.kind {
            var started = item
            started.replaceOutput("")
            started.state = .running
            started.exitCode = nil
            started.completedAt = nil
            events.append(.activityStarted(started))
        }
        let base = previous?.kind == item.kind ? previous : nil
        var change = ActivityUpdate(id: id)
        if let base, base.title != item.title { change.title = item.title }
        if let base, base.input != item.input { change.input = item.input }
        if item.state != .running {
            // Um aviso repetido depois do fim não apaga a saída nem publica de novo.
            guard base == nil || base?.state == .running else {
                items[id] = previous
                return []
            }
            change.output = item.output.isEmpty ? nil : item.output
            change.exitCode = item.exitCode
            change.state = item.state
            events.append(.activityCompleted(change))
        } else {
            let shown = base?.output ?? ""
            if item.output != shown {
                if item.output.hasPrefix(shown) {
                    change.outputDelta = String(item.output.dropFirst(shown.count))
                } else {
                    change.output = item.output
                }
            }
            if change != ActivityUpdate(id: id) { events.append(.activityUpdated(change)) }
        }
        return events
    }

    private func item(_ id: String, _ tool: JSONValue) -> ActivityItem {
        let input = tool["rawInput"]
        let title = tool["title"]?.string.map { AppText.verbatim($0) } ?? .tool
        let diffs = (tool["content"]?.array ?? []).filter { $0["type"]?.string == "diff" }
        var paths: [String] = []
        for path in (diffs + (tool["locations"]?.array ?? [])).compactMap({ $0["path"]?.string }) {
            let path = UnifiedDiff.relativePath(path, to: workingDirectory)
            if !paths.contains(path) { paths.append(path) }
        }

        let exitCode = Self.exitCode(tool["rawOutput"])
        let state: ActivityItem.State = switch tool["status"]?.string {
        case "completed": (exitCode ?? 0) == 0 ? .completed : .failed
        case "failed": declined.contains(id) ? .declined : .failed
        default: .running
        }

        func make(_ kind: ActivityItem.Kind, _ title: AppText, _ input: String?, output: String? = nil) -> ActivityItem {
            var item = ActivityItem(id: id, runID: runID, kind: kind, title: title, input: input)
            (item.output, item.exitCode, item.state) = (output ?? Self.output(tool) ?? "", exitCode, state)
            return item
        }
        switch tool["kind"]?.string {
        case "execute":
            return make(.command, (input?["command"]?.string ?? input?["CommandLine"]?.string).map { .verbatim($0) } ?? title,
                        input?["cwd"]?.string ?? input?["Cwd"]?.string)
        case "edit", "delete", "move":
            let deleted = tool["kind"]?.string == "delete"
            let patch = diffs.compactMap { diff -> String? in
                guard let path = diff["path"]?.string else { return nil }
                return UnifiedDiff.patch(path: UnifiedDiff.relativePath(path, to: workingDirectory), old: diff["oldText"]?.string,
                                         new: deleted ? nil : diff["newText"]?.string ?? "")
            }.joined(separator: "\n")
            // Em andamento, o trecho informado ainda pode não ser o arquivo inteiro.
            return make(.fileChange, paths.isEmpty ? title : CodexMapping.fileTitle(paths), paths.isEmpty ? nil : paths.joined(separator: "\n"),
                        output: state == .running ? "" : patch.isEmpty ? nil : patch)
        case "read":
            return make(.toolCall, paths.first.map { CodexMapping.fileTitle([$0]) }.map { AppText("activity.read", "Ler \($0)", $0) } ?? title, paths.first)
        case "search":
            return make(.search, ["pattern", "query", "Query", "Pattern"].lazy.compactMap { input?[$0]?.string }.first.map { .verbatim($0) } ?? title, paths.first)
        case "fetch":
            return make(.webSearch, title, nil)
        default:
            return make(.toolCall, title, CodexMapping.compact(input))
        }
    }

    // MARK: Saída

    private static func output(_ tool: JSONValue) -> String? {
        let blocks = (tool["content"]?.array ?? []).compactMap { $0["content"]?["text"]?.string }
        let raw = tool["rawOutput"]
        guard let text = blocks.isEmpty ? raw?["output"]?.string ?? raw?["content"]?.string : blocks.joined(separator: "\n") else { return nil }
        return clean(text)
    }

    /// Tira o que a CLI acrescenta à saída para o modelo; o código de saída já aparece à parte.
    private static func clean(_ text: String) -> String {
        var text = text
        if let header = text.range(of: #"^Command exited with code -?\d+\.\n\nCommand output:\n"#, options: .regularExpression) {
            text.removeSubrange(header)
        }
        if let footer = text.range(of: #"<shellId: \S+ completed with exit code -?\d+>\s*$"#, options: .regularExpression) {
            text.removeSubrange(footer)
        }
        return text
    }

    private static func exitCode(_ output: JSONValue?) -> Int? {
        let shell = output?["contents"]?.array?.first { $0["type"]?.string == "shell_exit" }
        return (output?["exit_code"] ?? output?["metadata"]?["exit"] ?? shell?["exitCode"])?.number.map { Int($0) }
    }
}
