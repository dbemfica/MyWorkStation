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

    @Test("a mesma matriz do Gitleaks e da inspeção do pacote: cada formato sai, e o que não é credencial fica")
    func sharedMatrix() {
        // Montados em memória. Só booleanos no `#expect`: a falha não revela o valor.
        let value = "s1Nt3" + "t1c0" + "t1c0", host = "@banco.exemplo.test/app"
        for (label, user, password) in [("com usuário", "pessoa", value), ("sem usuário", "", value), ("com arroba", "pessoa", "s1Nt@" + value),
                                        ("com dois-pontos", "pessoa", "s1Nt:" + value), ("codificada", "pessoa", "s1%40s1%40s1%40")] {
            let hidden = CredentialRedaction.redact("erro em postgres://\(user):" + password + host) == "erro em postgres://\(user):[oculto]" + host
            #expect(hidden, "\(label)")
        }
        let dashes = String(repeating: "-", count: 5), name = "X25519 PRIVATE" + " KEY"
        let key = CredentialRedaction.redact("\(dashes)BEGIN \(name)\(dashes)\nAb9+\n\(dashes)END \(name)\(dashes)") == "[oculto]"
        #expect(key)
        for text in ["https://exemplo.test:8443/pasta@2x", "postgres://pessoa:[oculto]@banco.exemplo.test/app", "https://pessoa@exemplo.test/app"] {
            #expect(CredentialRedaction.redact(text) == text)
        }
    }

    @Test("num texto cortado no começo, o resto de uma chave privada sai até o rodapé")
    func keyWithoutHeader() {
        let dashes = String(repeating: "-", count: 5), name = "RSA PRIVATE" + " KEY"
        let body = (1...4).map { _ in String(repeating: "Ab9+", count: 16) }.joined(separator: "\n")
        let hidden = CredentialRedaction.redactTail("\(body)\n\(dashes)END \(name)\(dashes)\nfalhou", with: CredentialRedaction.redact) == "[oculto]\nfalhou"
        #expect(hidden)
        #expect(CredentialRedaction.redactTail("linha\nfalhou", with: CredentialRedaction.redact) == "linha\nfalhou")
    }

    /// O custo cresce com o texto, não com o quadrado dele: antes, este tamanho levava muitos minutos.
    @Test("um texto longo sem espaços não trava o filtro", .timeLimit(.minutes(1)))
    func longRuns() {
        let text = String(repeating: "a", count: 200_000)
        #expect(CredentialRedaction.redact(text) == text)
    }
}
