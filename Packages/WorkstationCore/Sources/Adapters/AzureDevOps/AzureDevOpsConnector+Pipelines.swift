import Foundation
import Domain
import Application

/// Azure Pipelines: definições, execuções e logs.
extension AzureDevOpsConnector {
    /// Uma execução pode ter milhares de logs: lê poucos, só o final de cada um.
    static let maximumLogs = 10
    static let maximumLogLines = 2000
    static let maximumLogBytes = 512 * 1024

    public func listPipelines(scope: String) async throws -> [Pipeline] {
        let json = try await get("build/definitions", in: try checkedProject(scope), scope: .build)
        return (json["value"]?.array ?? []).compactMap { p in
            guard let id = p["id"]?.number.map({ String(Int($0)) }) else { return nil }
            return Pipeline(id: id, name: p["name"]?.string ?? id, scope: scope, canDispatch: true)
        }
    }

    public func listRuns(scope: String) async throws -> [PipelineRun] {
        let json = try await get("build/builds", in: try checkedProject(scope), query: [("$top", "30"), ("queryOrder", "queueTimeDescending")], scope: .build)
        return (json["value"]?.array ?? []).compactMap { r in
            guard let id = r["id"]?.number.map({ String(Int($0)) }) else { return nil }
            return PipelineRun(id: id, title: r["buildNumber"]?.string ?? id, pipeline: r["definition"]?["name"]?.string ?? "",
                               scope: scope, status: Self.runStatus(r["status"]?.string, r["result"]?.string),
                               branch: r["sourceBranch"]?.string.map(Self.shortRef), event: r["reason"]?.string,
                               url: webURL("_build/results?buildId=\(id)", project: scope), createdAt: Self.date(r["queueTime"]),
                               pipelineID: r["definition"]?["id"]?.number.map { String(Int($0)) })
        }
    }

    static func runStatus(_ status: String?, _ result: String?) -> PipelineRun.Status {
        switch status {
        case "notStarted", "postponed": return .queued
        case "inProgress", "cancelling": return .running
        case "completed":
            switch result {
            case "succeeded", "partiallySucceeded": return .succeeded
            case "failed": return .failed
            case "canceled": return .cancelled
            default: return .other
            }
        default: return .other
        }
    }

    private func queue(definition: String, ref: String, scope: String) async throws {
        guard let id = Int(definition) else { throw WorkError.notPermitted(AppText("adapters.couldntIdentifyThePipeline", "Não foi possível identificar o pipeline.")) }
        var body: [String: JSONValue] = ["definition": ["id": .number(Double(id))]]
        // Sem ref, o Azure usa a branch padrão do pipeline.
        if !ref.isEmpty { body["sourceBranch"] = .string(Self.fullRef(ref)) }
        _ = try await request("POST", "build/builds", in: try checkedProject(scope), body: .object(body), scope: .build, isWrite: true)
    }

    private func buildPath(_ run: PipelineRun) -> String { "build/builds/\(AzureDevOpsClient.encode(run.id))" }

    public func dispatch(_ pipeline: Pipeline, ref: String) async throws { try await queue(definition: pipeline.id, ref: ref, scope: pipeline.scope) }

    public func cancel(_ run: PipelineRun) async throws {
        _ = try await request("PATCH", buildPath(run), in: try checkedProject(run.scope), body: ["status": "cancelling"], scope: .build, isWrite: true)
    }

    /// O Azure Pipelines repete com uma nova execução da mesma definição e branch.
    public func rerun(_ run: PipelineRun) async throws {
        guard let definition = run.pipelineID, let branch = run.branch else {
            throw WorkError.notPermitted(AppText("adapters.couldntIdentifyThisRunsPipeline", "Não foi possível identificar o pipeline desta execução."))
        }
        try await queue(definition: definition, ref: branch, scope: run.scope)
    }

    /// Resumo da execução e final do log das tarefas que falharam ou, sem falhas, das últimas tarefas.
    public func log(_ run: PipelineRun) async throws -> String {
        let r = try await get(buildPath(run), in: try checkedProject(run.scope), scope: .build)
        var lines = ["Pipeline: \(r["definition"]?["name"]?.string ?? run.pipeline)",
                     "Execução: \(r["buildNumber"]?.string ?? run.id)",
                     "Estado: \(r["status"]?.string ?? "-") \(r["result"]?.string ?? "")",
                     "Branch: \(r["sourceBranch"]?.string.map(Self.shortRef) ?? "-")"]
        if let who = r["requestedFor"]?["displayName"]?.string { lines.append("Solicitada por: \(who)") }
        if let start = r["startTime"]?.string { lines.append("Início: \(start)") }
        if let end = r["finishTime"]?.string { lines.append("Fim: \(end)") }
        if let url = webURL("_build/results?buildId=\(run.id)", project: run.scope) { lines += ["", "Log completo: \(url.absoluteString)"] }
        do { lines += try await taskLogs(run) } catch is WorkError { lines += ["", "O log das tarefas não está disponível agora."] }
        return DiagnosticRedactor.redact(lines.joined(separator: "\n"))
    }

    private func taskLogs(_ run: PipelineRun) async throws -> [String] {
        let path = buildPath(run)
        let project = try checkedProject(run.scope)
        let records = try await get("\(path)/timeline", in: project, scope: .build)["records"]?.array ?? []
        let tasks = records.filter { $0["type"]?.string == "Task" && $0["log"]?["id"]?.number != nil }
            .sorted { ($0["startTime"]?.string ?? "", $0["order"]?.number ?? 0) < ($1["startTime"]?.string ?? "", $1["order"]?.number ?? 0) }
        let failed = tasks.filter { $0["result"]?.string == "failed" }
        let chosen = failed.isEmpty ? Array(tasks.suffix(Self.maximumLogs)) : Array(failed.prefix(Self.maximumLogs))
        guard !chosen.isEmpty else { return [] }
        let sizes = try await get("\(path)/logs", in: project, scope: .build)["value"]?.array ?? []
        let counts = Dictionary(sizes.compactMap { l in l["id"]?.number.map { (Int($0), Int(l["lineCount"]?.number ?? 0)) } }, uniquingKeysWith: { a, _ in a })
        var output: [String] = []
        var bytes = 0
        for task in chosen {
            guard let id = task["log"]?["id"]?.number.map(Int.init) else { continue }
            let start = max(0, (counts[id] ?? 0) - Self.maximumLogLines)
            let text = try await text("\(path)/logs/\(id)", in: project, query: start > 0 ? [("startLine", String(start))] : [], scope: .build)
            output += ["", "── \(task["name"]?.string ?? "Tarefa")\(start > 0 ? " (últimas \(Self.maximumLogLines) linhas)" : "")"]
            let room = Self.maximumLogBytes - bytes
            output.append(text.utf8.count > room ? String(decoding: text.utf8.suffix(room), as: UTF8.self) : text)
            bytes += text.utf8.count
            if bytes >= Self.maximumLogBytes { output.append("Log cortado: veja o restante no navegador."); break }
        }
        return output
    }
}
