import Testing
import Domain
import Application

@MainActor
@Suite("Escolhas do seletor de modelos")
struct ModelPickerStateTests {
    private let claude = ConnectorID("claude-code"), codex = ConnectorID("codex")
    private let work = AccountID("empresa")

    /// Conversa presa à conta Empresa do Claude Code.
    private func state(_ query: String, _ filter: ModelPickerCatalog.Filter, chosen: AgentAccountRef? = nil) -> ModelPickerState {
        ModelPickerState(query: query, filter: filter, chosen: chosen, account: { $0 == claude ? work : .main },
                         canSelect: { $0.providerID != claude || $0.accountID == work })
    }

    private func models(_ state: ModelPickerState) -> [String] {
        func entry(_ id: String, _ provider: ConnectorID, _ account: AccountID) -> ModelDescriptor {
            var model = ModelDescriptor(id: id, providerID: provider, displayName: id, vendor: "V", efforts: [], defaultEffort: nil, speeds: [])
            model.accountID = account
            return model
        }
        let catalog = ModelPickerCatalog(catalog: [entry("opus", claude, .main), entry("opus", claude, work), entry("gpt", codex, .main)],
                                         favorites: [], account: state.account)
        return catalog.models(query: state.query, filter: state.filter, selectedAccount: state.modelAccount?.accountID,
                              selectedProvider: state.modelAccount?.providerID).map(\.catalogID)
    }

    @Test("a busca procura em todos os agentes, então nenhum fica marcado")
    func searchSelectsNoAgent() {
        #expect(state("", .agent(claude)).selectedRow == AgentAccountRef(claude, work))
        #expect(state("gpt", .agent(claude)).selectedRow == nil)
        #expect(state("  ", .agent(claude)).selectedRow == AgentAccountRef(claude, work))
    }

    @Test("a conta que a conversa não pode usar oferece outra conversa, mas não esconde a busca")
    func searchIgnoresTheBlockedAccount() {
        let main = AgentAccountRef(claude, .main)
        #expect(state("", .agent(claude), chosen: main).blockedAccount == main)
        let search = state("gpt", .agent(claude), chosen: main)
        #expect(search.blockedAccount == nil)
        #expect(models(search) == ["codex/\(AccountID.main.rawValue)/gpt"])
        // No próprio agente, a busca mostra os modelos da conta da conversa.
        #expect(models(state("opus", .agent(claude), chosen: main)) == ["claude-code/empresa/opus"])
    }

    @Test("a conta escolhida que a conversa pode usar continua valendo na busca e nos favoritos")
    func selectableChoiceIsKept() {
        let extra = AgentAccountRef(codex, AccountID("extra"))
        #expect(state("gpt", .agent(codex), chosen: extra).modelAccount == extra)
        #expect(state("", .favorites, chosen: extra).modelAccount == extra)
        #expect(state("", .favorites, chosen: AgentAccountRef(claude, .main)).modelAccount == nil)
    }
}
