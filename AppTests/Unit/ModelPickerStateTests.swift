import Testing
import Domain
import Application

@MainActor
@Suite("Escolhas do seletor de modelos")
struct ModelPickerStateTests {
    private let claude = ConnectorID("claude-code"), codex = ConnectorID("codex")
    private let work = AccountID("empresa")

    /// Conversa com turnos na conta Empresa do Claude Code.
    private func state(_ query: String, _ filter: ModelPickerCatalog.Filter, chosen: AgentAccountRef? = nil) -> ModelPickerState {
        ModelPickerState(query: query, filter: filter, chosen: chosen, account: { $0 == claude ? work : .main },
                         movesAccount: { $0.providerID == claude && $0.accountID != work })
    }

    private func models(_ state: ModelPickerState) -> [String] {
        func entry(_ id: String, _ provider: ConnectorID, _ account: AccountID) -> ModelDescriptor {
            var model = ModelDescriptor(id: id, providerID: provider, displayName: id, vendor: "V", efforts: [], defaultEffort: nil, speeds: [])
            model.accountID = account
            return model
        }
        let catalog = ModelPickerCatalog(catalog: [entry("opus", claude, .main), entry("opus", claude, work), entry("gpt", codex, .main)],
                                         favorites: [], account: state.account)
        return catalog.models(query: state.query, filter: state.filter, selectedAccount: state.chosen?.accountID,
                              selectedProvider: state.chosen?.providerID).map(\.catalogID)
    }

    @Test("a busca procura em todos os agentes, então nenhum fica marcado")
    func searchSelectsNoAgent() {
        #expect(state("", .agent(claude)).selectedRow == AgentAccountRef(claude, work))
        #expect(state("gpt", .agent(claude)).selectedRow == nil)
        #expect(state("  ", .agent(claude)).selectedRow == AgentAccountRef(claude, work))
    }

    @Test("outra conta do agente mostra os modelos dela e o aviso da troca; a da conversa, só os modelos")
    func otherAccountIsSelectable() {
        let main = AgentAccountRef(claude, .main)
        #expect(state("", .agent(claude), chosen: main).otherAccount == main)
        #expect(models(state("", .agent(claude), chosen: main)) == ["claude-code/\(AccountID.main.rawValue)/opus"])
        #expect(state("", .agent(claude)).otherAccount == nil)
        #expect(models(state("", .agent(claude))) == ["claude-code/empresa/opus"])
        let search = state("gpt", .agent(claude), chosen: main)
        #expect(search.otherAccount == nil)
        #expect(models(search) == ["codex/\(AccountID.main.rawValue)/gpt"])
        // A conta escolhida continua valendo na busca; sem escolha, vale a da conversa.
        #expect(models(state("opus", .agent(claude), chosen: main)) == ["claude-code/\(AccountID.main.rawValue)/opus"])
        #expect(models(state("opus", .agent(claude))) == ["claude-code/empresa/opus"])
    }

    @Test("nos favoritos, sem agente aberto, não há aviso de troca")
    func favoritesShowNoNote() {
        #expect(state("", .favorites, chosen: AgentAccountRef(claude, .main)).otherAccount == nil)
    }

    private func entry(_ id: String, _ ref: AgentAccountRef) -> ModelDescriptor {
        var model = ModelDescriptor(id: id, providerID: ref.providerID, displayName: id, vendor: "V", efforts: [], defaultEffort: nil, speeds: [])
        model.accountID = ref.accountID
        return model
    }

    /// Modelos listados e contas do aviso, como a tela os mostra.
    private func shown(_ state: ModelPickerState) -> (models: [String], notes: [AgentAccountRef]) {
        let catalog = ModelPickerCatalog(catalog: [entry("opus", AgentAccountRef(claude, .main)), entry("opus", AgentAccountRef(claude, work)),
                                                   entry("opus-gpt", AgentAccountRef(codex, .main))],
                                         favorites: ["opus"], account: state.account)
        let results = state.results(in: catalog)
        return (results.map(\.catalogID), state.movingAccounts(in: results))
    }

    @Test("o aviso acompanha a conta dos modelos listados no agente, na busca e nos favoritos")
    func notesFollowTheResults() {
        let main = AgentAccountRef(claude, .main)
        let mainOpus = entry("opus", main).catalogID, workOpus = entry("opus", AgentAccountRef(claude, work)).catalogID
        let codexOpus = entry("opus-gpt", AgentAccountRef(codex, .main)).catalogID
        #expect(shown(state("", .agent(claude), chosen: main)) == ([mainOpus], [main]))
        // Na busca, a conta aberta continua valendo, e o aviso também.
        #expect(shown(state("opus", .agent(claude), chosen: main)) == ([mainOpus, codexOpus], [main]))
        #expect(shown(state("gpt", .agent(claude), chosen: main)) == ([codexOpus], []))
        // Ir para Favoritos desiste da conta aberta: volta a da conversa.
        #expect(shown(state("", .favorites, chosen: main)) == ([workOpus], []))
        #expect(shown(state("opus", .favorites, chosen: main)) == ([workOpus, codexOpus], []))
        #expect(shown(state("", .agent(claude))) == ([workOpus], []))
        #expect(shown(state("opus", .agent(claude))) == ([workOpus, codexOpus], []))
    }

    @Test("outra conta escolhida e ainda sem envio avisa também nos favoritos")
    func pendingSelectionKeepsTheNote() {
        let main = AgentAccountRef(claude, .main)
        let pending = ModelPickerState(query: "", filter: .favorites, account: { _ in .main }, movesAccount: { $0 == main })
        #expect(shown(pending).notes == [main])
    }
}
