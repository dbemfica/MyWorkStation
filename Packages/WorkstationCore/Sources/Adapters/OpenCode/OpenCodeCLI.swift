import Foundation
import Domain

enum OpenCodeCLI {
    /// Soma os tokens de `opencode stats --json`.
    static func totalTokens(_ output: String) -> Int? {
        guard let value = try? JSONValue.parse(Data(output.utf8)), let tokens = value["tokens"] else { return nil }
        let counts = [tokens["input"], tokens["output"], tokens["reasoning"], tokens["cache"]?["read"], tokens["cache"]?["write"]]
        return counts.reduce(0) { $0 + Int($1?.number ?? 0) }
    }
}
