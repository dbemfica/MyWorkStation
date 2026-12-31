import Testing
import Domain

@Suite("Detalhes de erro sem credenciais")
struct CredentialRedactionTests {
    @Test("o detalhe externo perde a credencial e mantém o resto")
    func diagnostic() {
        let secret = "ghp_" + String(repeating: "a1", count: 12)
        // Só booleanos no `#expect`: a falha não revela o valor.
        let hidden = AppText.diagnostic("falhou com \(secret) em /tmp") == .verbatim("falhou com [oculto] em /tmp")
        let assigned = CredentialRedaction.redact("token=\(secret)") == "token=[oculto]"
        #expect(hidden && assigned)
        #expect(AppText.diagnostic("Sem espaço em disco.") == .verbatim("Sem espaço em disco."))
    }
}
