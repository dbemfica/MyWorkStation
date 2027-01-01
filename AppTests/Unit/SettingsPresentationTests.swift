import Foundation
import Testing
import Domain
import Application

@Suite("Configurações: seções e ações dos conectores")
struct SettingsPresentationTests {
    private static let states: [ConnectionState] = [
        .disconnected, .checking, .toolMissing(tool: "x"), .incompatibleVersion(found: "1", required: "2"), .loginRequired,
        .sessionExpired, .insufficientPermission("sem acesso"), .offline(lastSync: nil), .unavailable(reason: "em breve"),
        .error(NormalizedError(code: "teste", message: "falhou")), .ready(ConnectionDetails(account: "conta-sintetica")),
    ]

    @Test("o menu traz todas as seções, com nome e ícone próprios")
    func sections() {
        #expect(SettingsSection.allCases.map(\.title) == ["Conectores", "Projetos", "Aparência", "Chat", "Comandos", "Sessão e Git", "Ferramentas", "Ditado", "Desenvolvimento", "Aplicativo"])
        #expect(Set(SettingsSection.allCases.map(\.symbol)).count == SettingsSection.allCases.count)
    }

    @Test("a linha e os detalhes, juntos, oferecem todas as ações do estado, sem repetir", arguments: states)
    func noActionIsLost(state: ConnectionState) {
        let shown = [state.rowAction].compactMap { $0 } + state.detailActions
        #expect(shown.count == state.availableActions.count)
        #expect(Set(shown) == Set(state.availableActions))
    }

    @Test("a linha traz a ação que resolve o estado")
    func rowAction() {
        #expect(ConnectionState.ready(ConnectionDetails()).rowAction == .disconnect)
        #expect(ConnectionState.offline(lastSync: nil).rowAction == .reconnect)
        #expect(ConnectionState.sessionExpired.rowAction == .reconnect)
        #expect(ConnectionState.disconnected.rowAction == .connect)
        #expect(ConnectionState.toolMissing(tool: "x").rowAction == .testConnection)
        #expect(ConnectionState.checking.rowAction == nil)
    }

    @Test("problemas mostram a orientação sem expandir; o estado normal, só nos detalhes", arguments: states)
    func guidance(state: ConnectionState) {
        let calm: Bool = switch state {
        case .ready, .checking, .disconnected: true
        default: false
        }
        #expect(state.showsGuidanceInRow == !calm)
        if !calm { #expect(state.guidance?.isEmpty == false) }
    }

    @MainActor @Test("a seção aberta fica no modelo e começa em Conectores")
    func selectedSection() async {
        let model = await TestModel.make()
        #expect(model.settingsSection == .connectors)
        model.settingsSection = .dictation
        model.connectors.navigate(to: .agents)
        model.connectors.navigate(to: .settings)
        #expect(model.settingsSection == .dictation)
    }
}
