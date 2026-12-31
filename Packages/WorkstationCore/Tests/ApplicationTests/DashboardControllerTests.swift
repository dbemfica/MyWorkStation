import Foundation
import Testing
import Domain
import TestSupport
@testable import Application

/// Origem fictícia que conta as leituras e pode ficar presa até o teste liberar.
private final class FakeSource: DashboardSourcePort, @unchecked Sendable {
    private let lock = NSLock()
    private var _plans = 0, _histories: [DashboardWeek] = []
    private var _failure: (any Error)?
    private var _gate: AsyncStream<Void>?
    let id: ConnectorID
    init(_ id: ConnectorID) { self.id = id }

    var plans: Int { lock.withLock { _plans } }
    var histories: [DashboardWeek] { lock.withLock { _histories } }
    func fail(_ error: (any Error)?) { lock.withLock { _failure = error } }
    func hold() -> AsyncStream<Void>.Continuation {
        let (stream, continuation) = AsyncStream<Void>.makeStream()
        lock.withLock { _gate = stream }
        return continuation
    }

    func dashboardPlan() async throws -> DashboardPlan {
        let (number, gate, failure) = lock.withLock { _plans += 1; return (_plans, _gate, _failure) }
        if let gate { for await _ in gate {} }
        if let failure { throw failure }
        return DashboardPlan(assigned: [DashboardItem(source: id, service: "Teste", kind: .issue, kindLabel: "Issue", reference: "#\(number)",
                                                      project: "exemplo/app", title: "Leitura \(number)")])
    }

    func dashboardHistory(in week: DashboardWeek) async throws -> DashboardHistory {
        let failure = lock.withLock { _histories.append(week); return _failure }
        if let failure { throw failure }
        return DashboardHistory(week: week)
    }
}

private actor MemoryStore: DashboardStore {
    var saved: [ConnectorID: DashboardSnapshot]
    private(set) var loads = 0
    init(_ saved: [ConnectorID: DashboardSnapshot] = [:]) { self.saved = saved }
    func load() -> [ConnectorID: DashboardSnapshot] { loads += 1; return saved }
    func save(_ snapshots: [ConnectorID: DashboardSnapshot]) { saved = snapshots }
}

private struct Boom: Error {}

@MainActor
@Suite("Dashboard: cache e atualização")
struct DashboardControllerTests {
    static let zone = TimeZone(identifier: "America/Sao_Paulo")!
    static let id = ConnectorID("github")
    static let ready = ConnectionState.ready(ConnectionDetails(account: "pessoa", host: "github.com"))

    @MainActor private final class Clock { var now = try! Date("2026-12-23T10:00:00-03:00", strategy: .iso8601) }

    private let clock = Clock()
    private let source = FakeSource(id)

    private func make(_ store: MemoryStore, connected: Bool = true) -> DashboardController {
        let clock = clock, source = source
        let controller = DashboardController(store: store, order: { [Self.id] }, sources: { [(Self.id, source)] }, describe: { _ in "falhou" },
                                             now: { clock.now }, timeZone: { Self.zone })
        if connected { controller.connectionChanged(Self.id, Self.ready) }
        return controller
    }

    private func stored(_ store: MemoryStore, until condition: ([ConnectorID: DashboardSnapshot]) -> Bool) async throws {
        for _ in 0..<500 {
            if condition(await store.saved) { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        Issue.record("o arquivo não chegou ao estado esperado")
    }

    @Test func openingAgainWithinTheLifetimeReadsNothing() async throws {
        let store = MemoryStore()
        let c = make(store)
        await c.refresh()
        #expect((source.plans, source.histories.count) == (1, 1))
        clock.now += DashboardController.planLifetime - 1
        await c.refresh()
        #expect((source.plans, source.histories.count) == (1, 1))
        clock.now += 1
        await c.refresh()
        #expect((source.plans, source.histories.count) == (2, 1))
        #expect(c.summary.planned.map(\.title) == ["Leitura 2"])
    }

    @Test func aNewLaunchShowsTheFileWithoutReadingTheService() async throws {
        let store = MemoryStore()
        await make(store).refresh()
        try await stored(store) { $0[Self.id]?.plan != nil }
        let reopened = make(store)
        await reopened.refresh()
        #expect(source.plans == 1)
        #expect(reopened.summary.planned.map(\.title) == ["Leitura 1"])
        #expect(reopened.lastRead == clock.now)
    }

    @Test func theButtonReadsBothPartsAgain() async {
        let c = make(MemoryStore())
        await c.refresh()
        await c.refresh(force: true)
        #expect((source.plans, source.histories.count) == (2, 2))
    }

    @Test func requestsDuringAReadDoNotStartAnother() async throws {
        let c = make(MemoryStore())
        let gate = source.hold()
        let first = Task { await c.refresh() }
        while source.plans == 0 { await Task.yield() }
        #expect(c.isRefreshing)
        await c.refresh(force: true)
        gate.finish()
        await first.value
        #expect(source.plans == 1)
        #expect(!c.isRefreshing)
    }

    @Test func leavingTheScreenDoesNotDiscardTheRead() async throws {
        let c = make(MemoryStore())
        let gate = source.hold()
        let screen = Task { await c.refresh() }
        while source.plans == 0 { await Task.yield() }
        screen.cancel()
        gate.finish()
        await screen.value
        #expect(c.summary.planned.count == 1)
        #expect(c.errors.isEmpty)
    }

    @Test func failureKeepsTheLastDataAndWaitsBeforeTryingAgain() async {
        let c = make(MemoryStore())
        await c.refresh()
        source.fail(Boom())
        clock.now += DashboardController.planLifetime
        await c.refresh()
        #expect(c.errors == [Self.id: "falhou"])
        #expect(c.summary.planned.map(\.title) == ["Leitura 1"])
        await c.refresh()
        #expect(source.plans == 2)
        source.fail(nil)
        await c.refresh(force: true)
        #expect(c.errors.isEmpty)
        #expect(c.summary.planned.map(\.title) == ["Leitura 3"])
    }

    @Test func historyIsReadAgainAfterADayAndWhenTheWeekTurns() async {
        let c = make(MemoryStore())
        await c.refresh()
        clock.now += DashboardController.historyLifetime
        await c.refresh()
        #expect(source.histories.count == 2)
        // Segunda-feira logo depois da meia-noite, menos de um dia após a última leitura.
        clock.now = try! Date("2026-12-27T23:50:00-03:00", strategy: .iso8601)
        await c.refresh()
        clock.now += 1200
        await c.refresh()
        #expect(source.histories.count == 4)
        #expect(source.histories.last == c.summary.previousWeek)
    }

    @Test func anotherAccountNeverSeesTheOldData() async throws {
        let store = MemoryStore()
        let c = make(store)
        await c.refresh()
        c.connectionChanged(Self.id, .ready(ConnectionDetails(account: "outra", host: "github.com")))
        #expect(!c.summary.hasPlan)
        try await stored(store, until: \.isEmpty)
        await c.refresh()
        #expect(source.plans == 2)
    }

    @Test func aReadStartedByTheOldAccountIsDiscarded() async throws {
        let c = make(MemoryStore())
        let gate = source.hold()
        let read = Task { await c.refresh() }
        while source.plans == 0 { await Task.yield() }
        c.connectionChanged(Self.id, .disconnected)
        gate.finish()
        await read.value
        #expect(!c.summary.hasPlan)
    }

    @Test func disconnectingErasesTheFileEvenIfTheScreenWasNeverOpened() async throws {
        let store = MemoryStore([Self.id: DashboardSnapshot(account: "x", plan: DashboardPlan())])
        let c = make(store, connected: false)
        c.connectionChanged(Self.id, .disconnected)
        try await stored(store, until: \.isEmpty)
    }

    @Test func offlineAndExpiredSessionKeepTheCache() async {
        let c = make(MemoryStore())
        await c.refresh()
        for state in [ConnectionState.checking, .offline(lastSync: nil), .sessionExpired] { c.connectionChanged(Self.id, state) }
        #expect(c.summary.planned.count == 1)
    }

    @Test func aChangeMadeInTheAppExpiresOnlyThePlan() async {
        let c = make(MemoryStore())
        await c.refresh()
        c.expirePlans()
        await c.refresh()
        #expect((source.plans, source.histories.count) == (2, 1))
    }

    /// Montada oculta, a tela só lê quando aparece; depois confere os prazos a cada minuto, e lê só o que venceu.
    @Test func nothingIsReadWhileTheWindowIsHidden() async throws {
        let c = make(MemoryStore()), pace = VirtualPace()
        let round = c.makePolling(pace)
        @MainActor func finish() async throws {
            for _ in 0..<2_000 where round.isRunning { try await Task.sleep(for: .milliseconds(1)) }
            #expect(!round.isRunning)
        }
        round.use(by: "janela", .hidden)
        round.runNow()
        pace.advance(by: .seconds(3600))
        #expect(!round.isRunning && pace.wakeups == 0 && source.plans == 0)
        round.use(by: "janela", .visible)
        try await finish()
        #expect(source.plans == 1)
        clock.now += DashboardController.planLifetime
        pace.advance(by: .seconds(60) - .milliseconds(1))
        #expect(!round.isRunning)
        pace.advance(by: .milliseconds(1))
        try await finish()
        #expect(source.plans == 2)
        // Uma origem nova pede a leitura na hora, sem esperar o minuto.
        c.expirePlans()
        round.runNow()
        try await finish()
        #expect(source.plans == 3 && pace.pending == 1)
        round.use(by: "janela", .covered)
        #expect(pace.pending == 0)
        // A volta confere os prazos; o que ainda vale não é relido.
        round.use(by: "janela", .focused)
        #expect(round.isRunning)
        try await finish()
        #expect(source.plans == 3)
    }

    @Test func filteringDoesNotReadTheService() async {
        let c = make(MemoryStore())
        await c.refresh()
        c.filter = ConnectorID("azure-devops")
        #expect(c.summary.workload == 0)
        c.filter = nil
        #expect(c.summary.workload == 1)
        #expect(source.plans == 1)
    }

    @Test func disconnectingTheFilteredSourceShowsAllAgain() async {
        let c = make(MemoryStore())
        await c.refresh()
        c.filter = Self.id
        c.connectionChanged(Self.id, .disconnected)
        #expect(c.filter == nil)
    }

    @Test func aNewDayIsPublishedEvenIfTheDataIsTheSame() async {
        let c = make(MemoryStore())
        await c.refresh()
        let before = c.summary.today
        clock.now += 24 * 3600
        c.update()
        #expect(c.summary.today > before)
    }
}
