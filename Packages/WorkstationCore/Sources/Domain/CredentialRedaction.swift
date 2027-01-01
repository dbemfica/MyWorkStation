import Foundation

/// Oculta padrões de credenciais em textos de diagnóstico.
public enum CredentialRedaction {
    private static let patterns: [NSRegularExpression] = {
        let key = #"(?:api[_-]?key|token|secret|password|passwd|pat|private[_-]?key|secret[_-]?access[_-]?key|database[_-]?ur[li]|connection[_-]?string)"#
        return [
            // Chave privada inteira, ou até o fim do texto quando ele foi cortado antes do rodapé.
            #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----[\s\S]*?(?:-----END (?:[A-Z0-9]+ )*PRIVATE KEY-----|\z)"#,
            // Senha numa URL (`esquema://usuário:senha@servidor`), até o último `@`. Basta o último caractere do esquema:
            // procurar o esquema inteiro custa o quadrado do tamanho num texto longo sem espaços.
            #"([A-Za-z0-9+.\-]://[^\s/:@]*:)[^\s/]+(?=@)"#,
            #"(?i)(bearer\s+)[A-Za-z0-9\-\._~\+\/]+=*"#,
            #"(?i)(authorization:\s*basic\s+)[A-Za-z0-9\+\/]+=*"#,
            // Consome a string JSON inteira, inclusive espaços e aspas escapadas.
            #"(?i)("[\w.-]*(?:\#(key)|authorization)"\s*:\s*")(?:\\.|[^"\\])*(?=")"#,
            #"(?i)(\#(key)\s*[=:]\s*)(?:"(?:\\.|[^"\\])*"|'[^']*'|\S+)"#,
            #"github_pat_[A-Za-z0-9_]{20,}"#,
            #"[A-Za-z0-9_-]{75,76}AZDO[A-Za-z0-9_-]{4,5}"#,
            #"\b[a-z0-9]{52}\b"#,
            #"sk-[A-Za-z0-9_\-]{8,}"#, #"gh[pousr]_[A-Za-z0-9]{20,}"#, #"eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+"#,
        ].map { try! NSRegularExpression(pattern: $0) }
    }()
    private static let keyFooter = try! NSRegularExpression(pattern: "-----END (?:[A-Z0-9]+ )*PRIVATE KEY-----")

    @Sendable public static func redact(_ text: String) -> String {
        patterns.reduce(text) { text, regex in
            regex.stringByReplacingMatches(in: text, range: NSRange(text.startIndex..., in: text),
                                           withTemplate: regex.numberOfCaptureGroups > 0 ? "$1[oculto]" : "[oculto]")
        }
    }

    /// Para um texto sem o começo: um rodapé de chave privada sem o cabeçalho mostra que tudo antes dele pode ser da chave.
    public static func redactTail(_ text: String, with redact: (String) -> String) -> String {
        let text = redact(text)
        guard let last = keyFooter.matches(in: text, range: NSRange(text.startIndex..., in: text)).last,
              let footer = Range(last.range, in: text) else { return text }
        return "[oculto]" + text[footer.upperBound...]
    }
}

extension AppText {
    /// Detalhe de erro do sistema, de uma CLI ou de um provedor, com as credenciais ocultas.
    public static func diagnostic(_ text: String) -> AppText { .verbatim(CredentialRedaction.redact(text)) }
}
