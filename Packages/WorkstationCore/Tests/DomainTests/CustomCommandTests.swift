import Foundation
import Testing
@testable import Domain

@Suite("Comandos personalizados: cadastro")
struct CustomCommandTests {
    private let reserved = ["model", "clear", "compact", "context", "fork", "goal", "restart", "plan"]

    private func command(_ name: String, before: [CommandStep] = [], after: [CommandStep] = []) -> CustomCommand {
        CustomCommand(name: name, prompt: "Prompt de \(name)", before: before, after: after)
    }
    private func step(_ command: CustomCommand, _ arguments: String = "") -> CommandStep { CommandStep(.custom(command.id), arguments: arguments) }
    private func nameIssue(_ name: String, editing id: CustomCommandID? = nil, in all: [CustomCommand] = []) -> CustomCommandIssue? {
        CustomCommandRules.nameIssue(name, editing: id, in: all, reserved: reserved)
    }

    @Test(arguments: ["clean", "/clean", "  /clean  ", "2fa", "revisão_final-2"])
    func acceptsNamesWithOrWithoutTheSlash(name: String) { #expect(nameIssue(name) == nil) }

    @Test func normalizesSpacesAndOneSlash() {
        #expect(CustomCommandRules.normalizedName("  /clean ") == "clean")
        #expect(CustomCommandRules.normalizedName("//clean") == "/clean")
    }

    @Test(arguments: ["", "  ", "/"])
    func refusesAnEmptyName(name: String) { #expect(nameIssue(name) == .emptyName) }

    @Test(arguments: ["//clean", "-a", "_a", "a b", "a.b", "a:b", "a/b", "olá!"])
    func refusesOtherCharacters(name: String) { #expect(nameIssue(name) == .invalidName) }

    @Test func limitsTheName() {
        #expect(nameIssue(String(repeating: "a", count: 64)) == nil)
        #expect(nameIssue(String(repeating: "a", count: 65)) == .longName)
    }

    @Test func refusesReservedAndRepeatedNamesInAnyCase() {
        let clean = command("Clean")
        #expect(nameIssue("/CLEAR") == .reservedName("CLEAR"))
        #expect(nameIssue("clean", in: [clean]) == .repeatedName("clean"))
        #expect(nameIssue("CLEAN", editing: clean.id, in: [clean]) == nil)
    }

    @Test(arguments: ["", "  \n\n\t "])
    func refusesAnEmptyPrompt(prompt: String) { #expect(CustomCommandRules.promptIssue(prompt) == .emptyPrompt) }

    @Test func refusesItselfAndIndirectCyclesWithTheNames() {
        var a = command("a")
        a.before = [step(a)]
        #expect(CustomCommandRules.stepsIssue(a, in: [a], reserved: reserved) == .cycle(["a", "a"]))

        var x = command("x")
        let z = command("z", after: [step(x)])
        let y = command("y", before: [step(z)])
        x.after = [step(y)]
        #expect(CustomCommandRules.stepsIssue(x, in: [command("x"), y, z], reserved: reserved) == .cycle(["x", "y", "z", "x"]))
    }

    @Test func acceptsTheSameCommandInIndependentPositions() throws {
        let clean = command("clean")
        let review = command("review", before: [step(clean), step(clean)], after: [step(clean)])
        #expect(CustomCommandRules.stepsIssue(review, in: [clean], reserved: reserved) == nil)
        #expect(try CustomCommandRules.expand(review, arguments: "", in: [clean, review], reserved: reserved).get().map(\.name) == ["clean", "clean", "review", "clean"])
    }

    @Test func limitsTheExpandedSteps() {
        var all = [command("n0")]
        for n in 1...40 { all.append(command("n\(n)", before: [step(all[n - 1]), step(all[n - 1])])) }
        // 2^40 etapas: a conta não pode expandir para contar.
        #expect(CustomCommandRules.stepsIssue(all[40], in: all, reserved: reserved) == .tooManySteps)
        #expect(CustomCommandRules.stepsIssue(all[4], in: all, reserved: reserved) == nil)
    }

    @Test func aChangeCannotPushAnotherCommandOverTheLimit() {
        let small = command("pequeno")
        let big = command("grande", before: Array(repeating: step(small), count: 30))
        var edited = small
        edited.after = [CommandStep(.app("context"))]
        #expect(CustomCommandRules.stepsIssue(edited, in: [small, big], reserved: reserved) == .tooManySteps)
    }

    @Test func refusesAMissingOrShadowedStep() {
        let gone = command("gone"), plan = command("Plan")
        #expect(CustomCommandRules.stepsIssue(command("a", before: [step(gone)]), in: [], reserved: reserved) == .missingStep)
        #expect(CustomCommandRules.stepsIssue(command("a", before: [step(plan)]), in: [plan], reserved: reserved) == .reservedName("Plan"))
    }

    @Test func listsWhoUsesACommand() {
        let clean = command("clean")
        let a = command("a", before: [step(clean)]), b = command("b", after: [step(clean)])
        #expect(CustomCommandRules.references(to: clean.id, in: [clean, a, b, command("c")]).map(\.name) == ["a", "b"])
    }

    @Test func nestedStepsRunInsideOut() throws {
        let inner = command("inner"), clean = command("clean", before: [step(inner)], after: [CommandStep(.app("context"))])
        let agent = CommandStep(.agent(ConnectorID("codex"), "review"), arguments: " rápido ")
        let review = command("review", before: [step(clean, "só Swift")], after: [agent])
        let steps = try CustomCommandRules.expand(review, arguments: "foque na autenticação", in: [inner, clean, review], reserved: reserved).get()
        #expect(steps.map(\.name) == ["inner", "clean", "context", "review", "review"])
        #expect(steps.map(\.phase) == [.before, .before, .before, .main, .after])
        #expect(steps.map(\.action) == [.prompt("Prompt de inner"), .prompt("Prompt de clean\n\nsó Swift"), .app("context"),
                                       .prompt("Prompt de review\n\nfoque na autenticação"), .agent(ConnectorID("codex"), "review", "rápido")])
    }

    @Test func thePromptIsKeptAsWritten() {
        #expect(CustomCommandRules.compose(prompt: "  a\n", arguments: " ") == "  a\n")
        #expect(CustomCommandRules.compose(prompt: "a", arguments: " b ") == "a\n\nb")
    }
}

@Suite("Comandos personalizados: conversa")
struct CommandSequenceSessionTests {
    private let selection = AgentSelection(providerID: ConnectorID("codex"), modelID: "m")
    private func session() -> AgentSession { AgentSession(title: "T", project: "P", selection: selection) }
    private func sequence() -> CommandSequence {
        CommandSequence(typed: "/review x", steps: [.init(name: "clean", phase: .before, action: .prompt("Limpe")),
                                                    .init(name: "review", phase: .main, action: .prompt("Revise\n\nx"))], selection: selection)
    }

    @Test func survivesSavingAndOldStatesOpen() throws {
        var s = session()
        s.commandSequence = sequence()
        s.queuedMessages = [QueuedMessage(text: "/review x", sequence: sequence())]
        var m = Message(role: .user, text: "/clean")
        m.delivered = "Limpe"
        m.step = s.commandSequence?.mark
        s.messages = [m]
        let data = try JSONEncoder().encode(s)
        #expect(try JSONDecoder().decode(AgentSession.self, from: data) == s)

        let old = try JSONDecoder().decode(QueuedMessage.self, from: Data(#"{"id":"\#(UUID().uuidString)","text":"/review","context":[],"createdAt":0}"#.utf8))
        #expect(old.sequence == nil)
    }

    @Test func staysAtWorkBetweenSteps() {
        var s = session()
        s.status = .completed
        #expect(SessionOrganizer.sidebar([s], now: Date()).working.isEmpty)
        s.commandSequence = sequence()
        #expect(SessionOrganizer.sidebar([s], now: Date()).working.count == 1)
        #expect(s.badge(now: Date())?.kind == .working)
        #expect(s.canInterrupt)
        s.commandSequence?.state = .interrupted
        #expect(SessionOrganizer.sidebar([s], now: Date()).working.isEmpty)
        #expect(!s.canInterrupt)
    }

    @Test func automaticStepsAreNotTyped() {
        var s = session()
        var origin = Message(role: .user, text: "/review https://github.com/exemplo/app/issues/12", selection: selection)
        origin.startsSequence = true
        var step = Message(role: .user, text: "/clean", selection: selection)
        step.step = sequence().mark
        step.delivered = "Limpe https://github.com/exemplo/app/issues/99"
        s.messages = [origin, step]
        #expect(SessionDetails(s).userMessages == 1)
        #expect(SessionReferences.mentioned(in: s).map(\.number) == [12])
    }

    @Test func anotherAgentReceivesTheExpandedInstructionOnce() {
        var s = session()
        var origin = Message(role: .user, text: "/review x", selection: selection)
        origin.startsSequence = true
        var main = Message(role: .user, text: "/review x", selection: selection)
        main.step = sequence().mark
        main.delivered = "Revise\n\nx"
        s.messages = [origin, main, Message(role: .agent, text: "Revisado", selection: selection)]
        let plan = HandoffPlanner.plan(s, for: AgentAccountRef(ConnectorID("claude-code"), .main))
        #expect(plan.entries.map(\.text) == ["Revise\n\nx", "Revisado"])
    }
}
