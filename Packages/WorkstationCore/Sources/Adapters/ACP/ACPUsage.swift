import Foundation
import Domain

/// Uso de um turno ACP: a janela de contexto chega durante a resposta e os tokens, no fim dela.
struct ACPUsage {
    private var usage = TokenUsage()
    /// Custo acumulado da sessão, em dólares.
    private(set) var sessionCost: Double?

    /// Aplica um `usage_update`; devolve o uso só quando algo mudou.
    mutating func update(_ update: JSONValue) -> TokenUsage? {
        let before = usage
        // Há CLI que abre o turno com `used: 0`, antes de falar com o modelo.
        if let used = update["used"]?.number, let size = update["size"]?.number, used > 0, size > 0 {
            usage.contextTokens = Int(used)
            usage.contextWindow = Int(size)
        }
        if update["cost"]?["currency"]?.string == "USD", let amount = update["cost"]?["amount"]?.number { sessionCost = amount }
        // Parcial do turno que o Antigravity envia a cada chamada ao modelo.
        if let tokens = Self.tokens(update["_meta"]?["antigravity"]?["turnUsage"]) { setTokens(tokens) }
        return usage == before ? nil : usage
    }

    /// Fecha o turno com os tokens do resultado. `previousCost` é o acumulado antes do turno, se conhecido.
    mutating func finish(_ result: JSONValue, previousCost: Double?) -> TokenUsage? {
        let before = usage
        if let tokens = Self.tokens(result["usage"]) { setTokens(tokens) }
        if let sessionCost, let previousCost, sessionCost >= previousCost { usage.costUSD = sessionCost - previousCost }
        return usage == before ? nil : usage
    }

    private mutating func setTokens(_ tokens: TokenUsage) {
        var tokens = tokens
        tokens.contextTokens = usage.contextTokens
        tokens.contextWindow = usage.contextWindow
        usage = tokens
    }

    /// Cada CLI soma de um jeito; o `totalTokens` mostra se o cache está na entrada e se o raciocínio está na saída.
    static func tokens(_ value: JSONValue?) -> TokenUsage? {
        func int(_ key: String) -> Int { max(0, Int(value?[key]?.number ?? 0)) }
        let read = int("cachedReadTokens"), write = int("cachedWriteTokens"), thought = int("thoughtTokens"), total = int("totalTokens")
        var input = int("inputTokens"), output = int("outputTokens")
        if total > 0, total < input + read + write + output { input = max(0, input - read - write) }
        if thought > 0, total == input + read + write + output + thought { output += thought }
        let usage = TokenUsage(inputTokens: input, cachedInputTokens: read, cacheWriteTokens: write, outputTokens: output, reasoningTokens: thought)
        return usage.totalTokens > 0 ? usage : nil
    }
}
