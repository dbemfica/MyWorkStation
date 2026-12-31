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

    @Test("chave privada sai inteira, mesmo cortada antes do fim", arguments: ["", "RSA ", "OPENSSH "])
    func privateKeys(kind: String) {
        // Montada em memória: o arquivo não tem nada parecido com uma chave.
        let dashes = String(repeating: "-", count: 5), name = kind + "PRIVATE" + " KEY"
        let body = (1...4).map { _ in String(repeating: "Ab9+", count: 16) }.joined(separator: "\n")
        let open = "\(dashes)BEGIN \(name)\(dashes)\n\(body)"
        let whole = CredentialRedaction.redact("antes\n\(open)\n\(dashes)END \(name)\(dashes)\ndepois") == "antes\n[oculto]\ndepois"
        let cut = CredentialRedaction.redact("antes\n\(open)") == "antes\n[oculto]"
        #expect(whole && cut)
    }

    @Test("a senha escrita numa URL sai; o endereço fica")
    func urlPasswords() {
        let password = String(repeating: "s1", count: 6)
        let hidden = CredentialRedaction.redact("falhou em postgres://pessoa:\(password)@banco.exemplo.test/app") == "falhou em postgres://pessoa:[oculto]@banco.exemplo.test/app"
        #expect(hidden)
        #expect(CredentialRedaction.redact("http://localhost:3000/a@b") == "http://localhost:3000/a@b")
    }
}
