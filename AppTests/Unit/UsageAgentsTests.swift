import Testing
import Domain

@MainActor
@Suite("Agentes na tela Uso")
struct UsageAgentsTests {
    @Test("a tela Uso consulta só os agentes conectados")
    func onlyConnectedAgentsAreListed() async {
        let model = await TestModel.make()
        #expect(model.usageAgents.isEmpty)
        await model.connectors.run(.connect, on: TestModel.agent)
        #expect(model.usageAgents.map(\.id) == [TestModel.agent])
        await model.connectors.run(.disconnect, on: TestModel.agent)
        #expect(model.usageAgents.isEmpty)
    }
}
