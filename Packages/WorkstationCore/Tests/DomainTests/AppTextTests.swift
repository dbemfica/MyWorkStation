import Foundation
import Testing
@testable import Domain

@Suite("Textos próprios que nascem no pacote")
struct AppTextTests {
    @Test("o erro guarda a chave e mantém o texto em português no campo de sempre")
    func errorKeepsSource() throws {
        let tool = "gh"
        let error = NormalizedError(code: "x", message: AppText("error.sample", "\(tool) falhou \(2) vezes.", tool, 2),
                                    recovery: AppText("error.retry", "Tente de novo."))
        #expect(error.message == "gh falhou 2 vezes.")
        #expect(error.recovery == "Tente de novo.")
        #expect(error.messageText?.key == "error.sample")
        #expect(error.messageText?.arguments == [.text("gh"), .count(2)])
        let restored = try JSONDecoder().decode(NormalizedError.self, from: JSONEncoder().encode(error))
        #expect(restored.messageText == error.messageText)
        #expect(restored.recoveryText == error.recoveryText)
    }

    @Test("o texto estruturado não muda a identidade do erro")
    func equalityIgnoresStructure() {
        let structured = NormalizedError(code: "x", message: AppText("error.offline", "Sem rede."))
        #expect(structured == NormalizedError(code: "x", message: "Sem rede."))
        #expect(structured.hashValue == NormalizedError(code: "x", message: "Sem rede.").hashValue)
    }

    @Test("erro e aviso antigos continuam literais")
    func oldDataStaysLiteral() throws {
        let error = try JSONDecoder().decode(NormalizedError.self, from: Data(#"{"code":"x","message":"Antigo."}"#.utf8))
        #expect(error.message == "Antigo." && error.messageText == nil)
        let old = Message(role: .system, text: "Execução interrompida.")
        #expect(old.notice == nil)
        let restored = try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(old))
        #expect(restored == old)
    }

    @Test("o aviso novo leva o texto em português, que é o que vai ao agente")
    func noticeKeepsText() throws {
        let notice = Message(notice: AppText("notice.sample", "Conta “\("Empresa")”.", "Empresa"))
        #expect(notice.role == .system && notice.text == "Conta “Empresa”.")
        let restored = try JSONDecoder().decode(Message.self, from: JSONEncoder().encode(notice))
        #expect(restored.notice == notice.notice)
    }

    @Test("detalhe externo não tem chave; um texto pode conter outro")
    func verbatimAndNested() {
        #expect(AppText.verbatim("saída da CLI").key.isEmpty)
        let inner = AppText("mode.auto", "Automático")
        let outer = AppText("notice.mode", "Usa \(inner).", inner)
        #expect(outer.source == "Usa Automático.")
        #expect(outer.arguments == [.nested(inner)])
    }
}

@Suite struct AppTextRedactionTests {
    /// O parâmetro também vai para a tela e para o estado salvo: ocultar só o texto fonte deixaria o dado escapar.
    @Test func mappingReachesEveryParameter() throws {
        let inner = AppText("error.detail", "Detalhe: pasta-secreta", "pasta-secreta")
        let error = NormalizedError(code: "x", message: AppText("a.b", "Falhou em pasta-secreta", "pasta-secreta"),
                                    recovery: .joined([AppText("c.d", "Tente de novo."), inner]))
        let clean = error.mapping { $0.replacingOccurrences(of: "pasta-secreta", with: "…") }
        #expect(clean.message == "Falhou em …")
        #expect(clean.recovery == "Tente de novo. Detalhe: …")
        let saved = String(decoding: try JSONEncoder().encode(clean), as: UTF8.self)
        #expect(!saved.contains("pasta-secreta"))
        #expect(clean.shownMessage.key == "a.b")
    }
}
