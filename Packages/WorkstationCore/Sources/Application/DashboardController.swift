import Foundation
import Observation
import Domain

/// Dados do Dashboard: mostra o que está guardado e só consulta os serviços quando uma parte vence ou a pessoa pede.
/// Uma falha mantém os últimos dados da origem afetada.
@MainActor
@Observable
public final class DashboardController {
    public static let planLifetime: TimeInterval = 15 * 60
    /// A semana anterior já terminou, então muda pouco.
    public static let historyLifetime: TimeInterval = 24 * 60 * 60

    public private(set) var summary: DashboardSummary
    /// Leitura mais antiga entre os planos mostrados.
    public private(set) var lastRead: Date?
    public private(set) var errors: [ConnectorID: AppText] = [:]
    public private(set) var isRefreshing = false
    /// Origem mostrada; `nil` mostra todas.
    public var filter: ConnectorID? { didSet { if filter != oldValue { update() } } }

    private enum Account: Equatable { case connected(String), disconnected }
    private struct Attempt { var plan: Date?; var history: Date? }

    @ObservationIgnored private var snapshots: [ConnectorID: DashboardSnapshot] = [:]
    @ObservationIgnored private var accounts: [ConnectorID: Account] = [:]
    @ObservationIgnored private var attempts: [ConnectorID: Attempt] = [:]
    @ObservationIgnored private var expired: Set<ConnectorID> = []
    @ObservationIgnored private var reading: Set<ConnectorID> = [] { didSet { isRefreshing = !reading.isEmpty } }
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var writer: Task<Void, Never>?
    @ObservationIgnored private var needsSave = false

    @ObservationIgnored private let store: any DashboardStore
    @ObservationIgnored private let order: @MainActor () -> [ConnectorID]
    @ObservationIgnored private let sources: @MainActor () -> [(ConnectorID, any DashboardSourcePort)]
    @ObservationIgnored private let issuesInSession: @MainActor () -> Set<String>
    @ObservationIgnored private let describe: @MainActor (any Error) -> AppText
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let timeZone: @MainActor () -> TimeZone

    /// - Parameters:
    ///   - order: origens que podem aparecer, na ordem em que aparecem.
    ///   - sources: origens conectadas agora.
    ///   - issuesInSession: issues com sessão ligada, como `dono/repo#12` em minúsculas.
    public init(store: any DashboardStore, order: @escaping @MainActor () -> [ConnectorID],
                sources: @escaping @MainActor () -> [(ConnectorID, any DashboardSourcePort)],
                issuesInSession: @escaping @MainActor () -> Set<String> = { [] },
                describe: @escaping @MainActor (any Error) -> AppText,
                now: @escaping @MainActor () -> Date = { Date() },
                timeZone: @escaping @MainActor () -> TimeZone = { .current }) {
        self.store = store
        self.order = order
        self.sources = sources
        self.issuesInSession = issuesInSession
        self.describe = describe
        self.now = now
        self.timeZone = timeZone
        summary = DashboardSummary(snapshots: [:], order: order(), filter: nil, now: now(), timeZone: timeZone())
    }

    // MARK: Leitura

    /// Lê só o que venceu; `force` lê tudo. Uma origem já em leitura não é lida de novo.
    /// A leitura termina mesmo que a tela seja fechada, para o resultado ficar guardado.
    public func refresh(force: Bool = false) async {
        await load()
        let week = DashboardWeek.containing(now(), timeZone: timeZone()).previous(timeZone: timeZone())
        var tasks: [Task<Void, Never>] = []
        for (id, port) in sources() where !reading.contains(id) {
            guard case .connected(let account) = accounts[id] else { continue }
            let plan = force || needsPlan(id), history = force || needsHistory(id, week: week)
            guard plan || history else { continue }
            reading.insert(id)
            tasks.append(Task { await read(id, port, account: account, plan: plan, history: history ? week : nil) })
        }
        for task in tasks { await task.value }
        // O dia ou as sessões ligadas podem ter mudado desde o último cálculo.
        update()
    }

    /// Lê o que venceu ao abrir a tela e a cada volta dela, e confere os prazos de tempos em tempos enquanto está à vista.
    @ObservationIgnored public private(set) lazy var polling = makePolling(SystemPaceScheduler.shared)

    func makePolling(_ scheduler: any PaceScheduler) -> PeriodicRound {
        PeriodicRound(scheduler: scheduler, resume: .always, pace: { RefreshPace($0).dashboard }) { [weak self] in await self?.refresh() }
    }

    /// Algo mudou no serviço pelo próprio app: a próxima abertura relê os planos.
    public func expirePlans() { expired.formUnion(accounts.keys) }

    private func isDue(_ dates: Date?..., after lifetime: TimeInterval) -> Bool {
        guard let last = dates.compactMap(\.self).max() else { return true }
        let age = now().timeIntervalSince(last)
        // Idade negativa: o relógio do Mac voltou.
        return age >= lifetime || age < 0
    }

    private func needsPlan(_ id: ConnectorID) -> Bool {
        expired.contains(id) || isDue(snapshots[id]?.plan == nil ? nil : snapshots[id]?.planReadAt, attempts[id]?.plan, after: Self.planLifetime)
    }

    private func needsHistory(_ id: ConnectorID, week: DashboardWeek) -> Bool {
        // Depois de uma falha, tenta de novo no ritmo do plano.
        guard isDue(attempts[id]?.history, after: Self.planLifetime) else { return false }
        guard let snapshot = snapshots[id], snapshot.history?.week == week else { return true }
        return isDue(snapshot.historyReadAt, after: Self.historyLifetime)
    }

    private func read(_ id: ConnectorID, _ port: any DashboardSourcePort, account: String, plan readsPlan: Bool, history week: DashboardWeek?) async {
        expired.remove(id)
        async let planResult = Self.result(readsPlan) { try await port.dashboardPlan() }
        async let historyResult = Self.result(week != nil) { try await port.dashboardHistory(in: week!) }
        let (plan, history) = await (planResult, historyResult)
        reading.remove(id)
        // A conta mudou durante a leitura: o resultado é de outra pessoa.
        guard accounts[id] == .connected(account) else { return }

        let moment = now()
        var snapshot = snapshots[id] ?? DashboardSnapshot(account: account)
        var attempt = attempts[id] ?? Attempt()
        var failure: (any Error)?
        switch history {
        case .success(let value): snapshot.history = value; snapshot.historyReadAt = moment; attempt.history = nil
        case .failure(let error): failure = error; attempt.history = moment
        case nil: break
        }
        switch plan {
        case .success(let value): snapshot.plan = value; snapshot.planReadAt = moment; attempt.plan = nil
        case .failure(let error): failure = error; attempt.plan = moment
        case nil: break
        }
        attempts[id] = attempt
        // O aviso só sai quando nenhuma das partes está com a última tentativa em falha.
        if let failure { errors[id] = describe(failure) } else if attempt.plan == nil, attempt.history == nil { errors[id] = nil }
        if snapshot.plan != nil || snapshot.history != nil, snapshot != snapshots[id] {
            snapshots[id] = snapshot
            save()
        }
        update()
    }

    private nonisolated static func result<T: Sendable>(_ wanted: Bool, _ body: @Sendable () async throws -> T) async -> Result<T, any Error>? {
        guard wanted else { return nil }
        do { return .success(try await body()) } catch { return .failure(error) }
    }

    // MARK: Conta

    /// Os dados pertencem à conta que os leu. Trocar de conta ou desconectar os apaga; uma falha de conexão, não.
    public func connectionChanged(_ id: ConnectorID, _ state: ConnectionState) {
        switch state {
        case .ready(let details):
            let account = [details.account, details.host, details.organization, details.project].map { $0 ?? "" }.joined(separator: "\n")
            accounts[id] = .connected(account)
        case .disconnected: accounts[id] = .disconnected
        default: return
        }
        if loading == nil {
            // O arquivo pode ter dados desta origem mesmo que a tela nunca tenha sido aberta.
            if state == .disconnected { Task { await load() } }
        } else {
            discardForeignData()
        }
    }

    private func discardForeignData() {
        let kept = snapshots.filter { id, snapshot in accounts[id].map { $0 == .connected(snapshot.account) } ?? true }
        guard kept.count != snapshots.count else { return }
        for id in snapshots.keys where kept[id] == nil {
            attempts[id] = nil
            errors[id] = nil
        }
        snapshots = kept
        save()
        update()
    }

    // MARK: Arquivo

    private func load() async {
        if loading == nil {
            loading = Task {
                let stored = await store.load()
                snapshots = stored
                discardForeignData()
                update()
            }
        }
        await loading?.value
    }

    /// Uma gravação por vez; mudanças durante a escrita entram na seguinte.
    private func save() {
        needsSave = true
        guard writer == nil else { return }
        writer = Task {
            while needsSave {
                needsSave = false
                await store.save(snapshots)
            }
            writer = nil
        }
    }

    // MARK: Resumo

    /// Recalcula o que a tela mostra e só publica se mudou.
    public func update() {
        let new = DashboardSummary(snapshots: snapshots, order: order(), filter: filter, now: now(), timeZone: timeZone(),
                                   issuesInSession: issuesInSession())
        // A origem filtrada saiu do Dashboard: o botão dela também sumiu.
        if let filter, summary.sources.contains(filter), !new.sources.contains(filter) {
            self.filter = nil
            return
        }
        if new != summary { summary = new }
        let read = new.sources.filter { filter == nil || $0 == filter }.compactMap { snapshots[$0]?.planReadAt }.min()
        if read != lastRead { lastRead = read }
    }
}
