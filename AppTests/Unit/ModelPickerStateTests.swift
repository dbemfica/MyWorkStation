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
}
