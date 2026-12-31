import Foundation

/// Oculta padrões de credenciais em textos de diagnóstico.
public enum CredentialRedaction {
    public static func redact(_ text: String) -> String {
        var t = text
        let key = #"(?:api[_-]?key|token|secret|password|passwd|pat|private[_-]?key|secret[_-]?access[_-]?key|database[_-]?ur[li]|connection[_-]?string)"#
        let patterns = [
            // Chave privada inteira, ou até o fim do texto quando ele foi cortado antes do rodapé.
            #"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----[\s\S]*?(?:-----END (?:[A-Z0-9]+ )*PRIVATE KEY-----|\z)"#,
            // Senha numa URL (`esquema://usuário:senha@servidor`).
            #"([A-Za-z][A-Za-z0-9+.\-]*://[^\s/:@]*:)[^\s/@]+(?=@)"#,
            #"(?i)(bearer\s+)[A-Za-z0-9\-\._~\+\/]+=*"#,
            #"(?i)(authorization:\s*basic\s+)[A-Za-z0-9\+\/]+=*"#,
            // Consome a string JSON inteira, inclusive espaços e aspas escapadas.
            #"(?i)("[\w.-]*(?:\#(key)|authorization)"\s*:\s*")(?:\\.|[^"\\])*(?=")"#,
            #"(?i)(\#(key)\s*[=:]\s*)(?:"(?:\\.|[^"\\])*"|'[^']*'|\S+)"#,
            #"github_pat_[A-Za-z0-9_]{20,}"#,
            #"[A-Za-z0-9_-]{75,76}AZDO[A-Za-z0-9_-]{4,5}"#,
            #"\b[a-z0-9]{52}\b"#,
            #"sk-[A-Za-z0-9_\-]{8,}"#, #"gh[pousr]_[A-Za-z0-9]{20,}"#, #"eyJ[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+\.[A-Za-z0-9_\-]+"#,
        ]
        for p in patterns {
            if let regex = try? NSRegularExpression(pattern: p) {
                let range = NSRange(t.startIndex..., in: t)
                let template = regex.numberOfCaptureGroups > 0 ? "$1[oculto]" : "[oculto]"
                t = regex.stringByReplacingMatches(in: t, range: range, withTemplate: template)
            }
        }
        return t
    }
}

extension AppText {
    /// Detalhe de erro do sistema, de uma CLI ou de um provedor, com as credenciais ocultas.
    public static func diagnostic(_ text: String) -> AppText { .verbatim(CredentialRedaction.redact(text)) }
}
