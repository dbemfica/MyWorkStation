import Foundation
import Testing
import Domain
@testable import Application

@Suite("Fase 3: gatilhos e comandos do compositor")
struct ComposerCommandsTests {
    // MARK: Gatilhos `/`, `$` e `:`

    @Test func slashAtTheStartOpensTheCommandMenu() {
        let t = ComposerTrigger.detect(in: "/comp", cursor: 5)
        #expect(t == ComposerTrigger(kind: .command, query: "comp", location: 0, length: 5))
    }

    @Test func slashOutsideTheStartIsPlainText() {
        #expect(ComposerTrigger.detect(in: "veja /comp", cursor: 10) == nil)
        #expect(ComposerTrigger.detect(in: "/Users/ana", cursor: 10) == nil)
    }

    @Test func commandMenuClosesAfterTheFirstSpace() {
        #expect(ComposerTrigger.detect(in: "/goal termine", cursor: 13) == nil)
    }

    @Test func dollarMentionsASkillAnywhereAfterWhitespace() {
        let t = ComposerTrigger.detect(in: "use $rev", cursor: 8)
        #expect(t == ComposerTrigger(kind: .skillMention, query: "rev", location: 4, length: 4))
        #expect(ComposerTrigger.detect(in: "custa R$10", cursor: 10) == nil)
    }

    @Test func colonInsertsASkillOnlyAfterWhitespace() {
        let t = ComposerTrigger.detect(in: "faça :rev", cursor: 9)
        #expect(t == ComposerTrigger(kind: .skillInsert, query: "rev", location: 5, length: 4))
        #expect(ComposerTrigger.detect(in: "http://x", cursor: 8) == nil)
        #expect(ComposerTrigger.detect(in: "hora 10:30", cursor: 10) == nil)
    }

    @Test func triggerUsesTheWordAtTheCursor() {
        let t = ComposerTrigger.detect(in: "$re texto", cursor: 3)
        #expect(t == ComposerTrigger(kind: .skillMention, query: "re", location: 0, length: 3))
        #expect(ComposerTrigger.detect(in: "$re texto", cursor: 9) == nil)
    }

    @Test func emptyQueryRightAfterTheSigilStillOpensTheMenu() {
        #expect(ComposerTrigger.detect(in: "/", cursor: 1)?.query == "")
        #expect(ComposerTrigger.detect(in: "a $", cursor: 3)?.kind == .skillMention)
    }

    // MARK: Comandos

    @Test func appCommandsAreParsed() {
        #expect(SlashCommand.parse("/model") == .model)
        #expect(SlashCommand.parse("/clear") == .clear)
        #expect(SlashCommand.parse("  /compact  ") == .compact)
        #expect(SlashCommand.parse("/context") == .context)
        #expect(SlashCommand.parse("/fork") == .fork)
        #expect(SlashCommand.parse("/restart") == .restart)
    }

    @Test func goalSubcommandsAreParsed() {
        #expect(SlashCommand.parse("/goal") == .goal(.show))
        #expect(SlashCommand.parse("/goal clear") == .goal(.clear))
        #expect(SlashCommand.parse("/goal pause") == .goal(.pause))
        #expect(SlashCommand.parse("/goal resume") == .goal(.resume))
        #expect(SlashCommand.parse("/goal todos os testes passam\ne o build também") == .goal(.set("todos os testes passam\ne o build também")))
    }

    @Test func otherSlashWordsArePassedToTheProvider() {
        #expect(SlashCommand.parse("/review o PR") == .provider(name: "review", arguments: "o PR"))
        #expect(SlashCommand.parse("/figma:use") == .provider(name: "figma:use", arguments: ""))
    }

    @Test func textThatIsNotACommandIsNotParsed() {
        #expect(SlashCommand.parse("olá /model") == nil)
        #expect(SlashCommand.parse("/Users/ana/projeto") == nil)
        #expect(SlashCommand.parse("/") == nil)
        #expect(SlashCommand.parse("// comentário") == nil)
    }

    // MARK: Catálogo

    @Test func catalogListsAppCommandsThenProviderCommandsWithoutDuplicates() {
        let items = CommandCatalog.commands(query: "", providerCommands: ["compact", "review", "clear", "goal"])
        let names = items.map(\.name)
        #expect(Array(names.prefix(7)) == ["model", "clear", "compact", "context", "fork", "goal", "restart"])
        #expect(names.filter { $0 == "compact" }.count == 1)
        #expect(names.last == "review")
        #expect(items.last?.source == .provider)
    }

    @Test func catalogFiltersByPrefixBeforeSubstring() {
        let names = CommandCatalog.commands(query: "co", providerCommands: ["code-review"]).map(\.name)
        #expect(names == ["compact", "context", "code-review"])
        #expect(CommandCatalog.commands(query: "view", providerCommands: ["code-review"]).map(\.name) == ["code-review"])
    }

    @Test func catalogHidesUnsupportedAppCommands() {
        let names = CommandCatalog.commands(query: "", providerCommands: [], supports: { $0 != .compact && $0 != .goal }).map(\.name)
        #expect(!names.contains("compact"))
        #expect(!names.contains("goal"))
        #expect(names.contains("clear"))
    }

    @Test func skillsAreFilteredAndHiddenOnes() {
        let skills = [SkillInfo(name: "revisar", description: "Revisa", path: "/a/revisar/SKILL.md", source: "Claude"),
                      SkillInfo(name: "deploy", description: "Publica", path: "/a/deploy/SKILL.md", source: "Claude"),
                      SkillInfo(name: "rever-pr", description: "PR", path: "/b/rever-pr/SKILL.md", source: "Codex")]
        let names = CommandCatalog.skills(query: "rev", skills: skills, hidden: ["rever-pr"]).map(\.name)
        #expect(names == ["revisar"])
    }

    @Test func providerOnlySkillNamesAppearWhenNoFileIsKnown() {
        let skills = [SkillInfo(name: "revisar", description: "Revisa", path: "/a/revisar/SKILL.md", source: "Claude")]
        let items = CommandCatalog.skills(query: "", skills: skills, providerSkills: ["revisar", "figma:use"])
        #expect(items.map(\.name) == ["revisar", "figma:use"])
        #expect(items[1].source == "Agente")
    }

    // MARK: Inserção

    @Test func mentionInsertsTheProviderSyntax() {
        #expect(SkillInsertion.mention("revisar", style: .dollar, atStart: false) == "$revisar ")
        #expect(SkillInsertion.mention("revisar", style: .slash, atStart: true) == "/revisar ")
        // Comando de barra só vale no início; no meio do texto cita o nome.
        #expect(SkillInsertion.mention("revisar", style: .slash, atStart: false) == "skill revisar ")
    }

    @Test func applyingASuggestionReplacesTheTriggerWord() {
        let trigger = ComposerTrigger(kind: .skillMention, query: "rev", location: 4, length: 4)
        let (text, cursor) = trigger.apply("$revisar ", to: "use $rev agora")
        // Sem espaço duplo quando já há um espaço depois do gatilho.
        #expect(text == "use $revisar agora")
        #expect(cursor == 13)
    }
}
