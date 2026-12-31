import Foundation
import Domain

/// Cota da conta Copilot pelo `account.getQuota` do servidor da CLI (`copilot --headless --stdio`),
/// o mesmo método usado pelo SDK oficial. O ACP não expõe a cota e este servidor enquadra as
/// mensagens com `Content-Length`, por isso não passa pelo `JSONRPCClient`. Não chama o modelo.
enum CopilotQuota {
    static func read(executable: String, environment: [String: String]) async throws -> JSONValue {
        try await call("account.getQuota", executable: executable, environment: environment)
    }

    /// Quem está conectado e por onde (`user`, `gh-cli`…), sem nenhum token.
    static func account(executable: String, environment: [String: String]) async throws -> JSONValue {
        try await call("auth.getStatus", executable: executable, environment: environment)
    }

    private static func call(_ method: String, executable: String, environment: [String: String], timeout: Double = 20) async throws -> JSONValue {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: executable)
        process.arguments = ["--headless", "--stdio", "--no-auto-update"]
        process.environment = EnvironmentSanitizer.sanitize(environment)
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = FileHandle.nullDevice
        let chunks = AsyncStream<Data> { continuation in
            output.fileHandleForReading.readabilityHandler = { handle in
                let data = handle.availableData
                if data.isEmpty { continuation.finish() } else { continuation.yield(data) }
            }
        }
        try process.run()
        defer {
            output.fileHandleForReading.readabilityHandler = nil
            if process.isRunning { process.terminate() }
        }
        // Encerrar o processo no prazo fecha a saída e termina a leitura abaixo.
        let watchdog = Task {
            try await Task.sleep(for: .seconds(timeout))
            if process.isRunning { process.terminate() }
        }
        defer { watchdog.cancel() }

        let body = #"{"jsonrpc":"2.0","id":1,"method":"\#(method)","params":{}}"#
        try input.fileHandleForWriting.write(contentsOf: Data("Content-Length: \(body.utf8.count)\r\n\r\n\(body)".utf8))
        var buffer = Data()
        for await chunk in chunks {
            buffer.append(chunk)
            if let result = result(id: 1, in: buffer) { return result }
        }
        throw JSONRPCError.closed
    }

    /// `result` da resposta `id` entre as mensagens completas já recebidas.
    static func result(id: Int, in data: Data) -> JSONValue? {
        let separator = Data("\r\n\r\n".utf8)
        var rest = data[...]
        while let header = rest.range(of: separator) {
            let fields = String(decoding: rest[rest.startIndex..<header.lowerBound], as: UTF8.self)
            guard let length = fields.split(separator: "\r\n").lazy
                .compactMap({ $0.hasPrefix("Content-Length:") ? Int($0.dropFirst(15).trimmingCharacters(in: .whitespaces)) : nil })
                .first, rest.distance(from: header.upperBound, to: rest.endIndex) >= length else { return nil }
            let end = rest.index(header.upperBound, offsetBy: length)
            if let message = try? JSONValue.parse(Data(rest[header.upperBound..<end])), message["id"]?.number == Double(id) {
                return message["result"]
            }
            rest = rest[end...]
        }
        return nil
    }

    /// Só as cotas medidas; as ilimitadas não têm o que mostrar.
    static func limits(_ response: JSONValue) -> [UsageLimitWindow] {
        let labels: [String: AppText] = ["premium_interactions": .verbatim("Premium"), "chat": .verbatim("Chat"), "completions": AppText("quota.completions", "Completações")]
        guard let snapshots = response["quotaSnapshots"]?.objectValues else { return [] }
        return snapshots.keys.sorted().compactMap { key in
            guard let quota = snapshots[key], quota["isUnlimitedEntitlement"]?.bool != true,
                  let remaining = quota["remainingPercentage"]?.number else { return nil }
            let detail = quota["usedRequests"]?.number.flatMap { used in
                quota["entitlementRequests"]?.number.map { AppText("quota.usedOfTotal", "\(Int(used)) de \(Int($0))", "\(Int(used))", "\(Int($0))") }
            }
            return UsageLimitWindow(id: "copilot.\(key)", label: labels[key] ?? .verbatim(key), usedFraction: 1 - remaining / 100,
                                    resetsAt: quota["resetDate"]?.string.flatMap(ISO8601DateFormatter.date(flexible:)), detail: detail)
        }
    }
}
