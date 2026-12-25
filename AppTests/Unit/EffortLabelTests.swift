import Testing

@Suite("Nomes dos níveis de raciocínio")
struct EffortLabelTests {
    @Test("níveis próprios do OpenCode aparecem em português", arguments: [("default", "Padrão"), ("thinking", "Ativado")])
    func openCodeLevels(_ value: String, _ label: String) {
        #expect(EffortLabel.text(value) == label)
    }
}
