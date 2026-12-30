import Foundation

/// Escolha da pessoa para o idioma da interface. É o que fica salvo: o idioma calculado nunca substitui `system`.
public enum InterfaceLanguage: String, Hashable, Sendable, Codable, CaseIterable {
    case system
    case portuguese = "pt-BR"
    case english = "en-US"
}

/// Idiomas em que a interface existe.
public enum EffectiveLanguage: String, Hashable, Sendable, CaseIterable {
    case portuguese = "pt-BR"
    case english = "en-US"

    /// A escolha explícita sempre vence. Em `system`, vale o primeiro idioma compatível da lista do macOS;
    /// sem nenhum, inglês. A região sozinha não decide.
    public static func resolve(choice: InterfaceLanguage, preferred: [String]) -> EffectiveLanguage {
        switch choice {
        case .portuguese: .portuguese
        case .english: .english
        case .system: preferred.lazy.compactMap(matching).first ?? .english
        }
    }

    private static func matching(_ identifier: String) -> EffectiveLanguage? {
        let normalized = identifier.trimmingCharacters(in: .whitespaces).lowercased()
        switch normalized.split(omittingEmptySubsequences: false, whereSeparator: { "-_@".contains($0) }).first {
        case "pt": return .portuguese
        case "en": return .english
        default: return nil
        }
    }
}
