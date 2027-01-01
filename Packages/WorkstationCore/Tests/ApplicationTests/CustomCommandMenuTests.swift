import Foundation
import Testing
import Domain
@testable import Application

@Suite("Comandos personalizados: menu e preferências")
struct CustomCommandMenuTests {
    private func commands(_ names: String...) -> [CustomCommand] { names.map { CustomCommand(name: $0, prompt: "Primeira linha\nsegunda") } }

    @Test func appComesFirstThenCustomThenAgentWithoutRepeating() {
        let items = CommandCatalog.commands(query: "", custom: commands("Review", "clean"), providerCommands: ["review", "deploy", "CLEAR"])
        #expect(items.suffix(3).map(\.name) == ["Review", "clean", "deploy"])
        #expect(items.suffix(3).map(\.source) == [.custom, .custom, .provider])
        #expect(items.first { $0.name == "clean" }?.detail == "Primeira linha")
    }

    @Test func removingGivesTheAgentCommandBack() {
        #expect(CommandCatalog.commands(query: "review", custom: [], providerCommands: ["review"]).map(\.source) == [.provider])
    }

    @Test func aReservedNameBelongsToTheApp() {
        #expect(CommandCatalog.commands(query: "plan", custom: commands("Plan"), providerCommands: []).map(\.source) == [.app])
    }

    @Test func eachRelevanceGroupKeepsTheOrder() {
        let items = CommandCatalog.commands(query: "co", custom: commands("eco", "codar"), providerCommands: ["code", "disco"])
        #expect(items.map(\.name) == ["compact", "context", "codar", "code", "eco", "disco"])
    }

    @Test func preferencesKeepTheCommandsAndOldOnesOpenEmpty() throws {
        #expect(try JSONDecoder().decode(Preferences.self, from: Data("{}".utf8)).customCommands.isEmpty)
        var preferences = Preferences()
        preferences.customCommands = commands("clean")
        #expect(try JSONDecoder().decode(Preferences.self, from: JSONEncoder().encode(preferences)) == preferences)
    }
}
