import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// O título padrão acompanha o idioma; o que a pessoa ou o agente escreveu fica como está.
@MainActor
@Suite("Origem do título da sessão")
struct SessionTitleOriginTests {
    let codex = ConnectorID("codex")

    func makeController() -> SessionsController {
        let runtime = FakeAgentRuntime(providerID: codex)
        let controller = SessionsController(runtimeResolver: { $0 == runtime.providerID ? runtime : nil })
        controller.catalog = [ModelDescriptor(id: "m", providerID: codex, displayName: "M", vendor: "Teste", efforts: [],
                                              defaultEffort: nil, speeds: [], isDefault: true)]
        return controller
    }

    @Test func newSessionTitleIsTranslatable() {
        let controller = makeController()
        let id = controller.createSession(project: "Portal")
        #expect(controller.session(id)?.title == "Nova sessão")
        #expect(controller.session(id)?.titleText.key == "session.defaultTitle")
        #expect(controller.info(id)?.titleText.key == "session.defaultTitle")
    }

    @Test func typedTitleStaysLiteralEvenWhenEqualToTheDefault() {
        let controller = makeController()
        let id = controller.createSession(project: "Portal")
        controller.rename(id, title: "Nova sessão")
        #expect(controller.session(id)?.titleText.key == "")
        #expect(controller.info(id)?.titleText.key == "")
        controller.updateDraft(id, "Corrija o login")
        #expect(controller.send(id))
        #expect(controller.session(id)?.title == "Nova sessão")
    }

    @Test func clearingTheTitleRestoresTheDefault() {
        let controller = makeController()
        let id = controller.createSession(project: "Portal")
        controller.rename(id, title: "Meu título")
        controller.rename(id, title: "")
        #expect(controller.session(id)?.titleText.key == "session.defaultTitle")
    }

    @Test func firstMessageNamesTheSession() {
        let controller = makeController()
        let id = controller.createSession(project: "Portal")
        controller.updateDraft(id, "Corrija o login")
        #expect(controller.send(id))
        #expect(controller.session(id)?.title == "Corrija o login")
        #expect(controller.session(id)?.titleText.key == "")
    }

    @Test func oldStateKeepsTheTitleLiteral() throws {
        var session = AgentSession(title: "Nova sessão", project: "Portal", selection: AgentSelection(providerID: codex, modelID: "m"))
        session.setTitle("Nova sessão", origin: .provisional)
        var json = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(session)) as? [String: Any])
        #expect(json["titleOrigin"] != nil)
        json["titleOrigin"] = nil
        let old = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(old.titleOrigin == nil && old.titleText.key == "" && old.title == "Nova sessão")
        json["titleOrigin"] = ["future": 1]
        let unknown = try JSONDecoder().decode(AgentSession.self, from: JSONSerialization.data(withJSONObject: json))
        #expect(unknown.titleOrigin == nil)
    }

    @Test func copyKeepsWhatItWasCopiedFrom() {
        var session = AgentSession(title: "", project: "Portal", selection: AgentSelection(providerID: codex, modelID: "m"))
        session.setTitle("Revisão (cópia)", origin: .copy(of: "Revisão", origin: .explicit))
        #expect(session.titleText.key == "session.copyTitle")
        #expect(session.titleText.arguments == [.nested(.verbatim("Revisão"))])
        session.title = "Outro"
        #expect(session.titleText.key == "" && session.titleOrigin == nil)
    }
}
