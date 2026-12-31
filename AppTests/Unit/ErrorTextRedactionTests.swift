import Foundation
import Testing
import Domain

@Suite("Erros nas telas sem credenciais")
struct ErrorTextRedactionTests {
    @Test("o erro do sistema perde a credencial antes de aparecer")
    func systemError() {
        let secret = "ghp_" + String(repeating: "a1", count: 12)
        let error = NSError(domain: "teste", code: 1, userInfo: [NSLocalizedDescriptionKey: "falhou com token=\(secret)"])
        let hidden = WorkspaceErrorText.describe(error).source == "falhou com token=[oculto]"
        #expect(hidden)
    }
}
