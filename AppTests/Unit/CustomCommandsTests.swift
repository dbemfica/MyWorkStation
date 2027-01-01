import Foundation
import Observation
import Testing
import Domain
@testable import Application

@MainActor
@Suite("Comandos personalizados no app")
struct CustomCommandsTests {
    private func suggestions(_ text: String, in model: AppModel) throws -> [ComposerMenuItem] {
        let session = try #require(model.sessions.selectedSession)
        let trigger = try #require(ComposerTrigger.detect(in: text, cursor: text.utf16.count))
        return ComposerMenuItems.items(for: trigger, session: session, model: model)
    }

    @Test("criar, editar e remover muda o menu na hora, e escolher insere o nome para completar")
    func menuFollowsTheList() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        var command = CustomCommand(name: "codereview", prompt: "Revise as mudanças.\nSeja direto.")
        #expect(model.saveCommand(command))
        let item = try #require(try suggestions("/coder", in: model).first)
        #expect(item.title == .verbatim("/codereview"))
        #expect(item.detail == .verbatim("Revise as mudanças."))
        #expect(item.action == .insert("/codereview "))

        command.name = "revisar"
        #expect(model.saveCommand(command))
        #expect(model.preferences.customCommands.map(\.name) == ["revisar"])
        #expect(try suggestions("/coder", in: model).isEmpty)
        #expect(try suggestions("/revisa", in: model).contains { $0.title == .verbatim("/revisar") })

        #expect(model.removeCommand(command.id))
        #expect(try !suggestions("/", in: model).contains { $0.title == .verbatim("/revisar") })
    }

    @Test("o menu mostra todos os comandos do app e personalizados; só os do agente têm limite")
    func onlyAgentCommandsAreLimited() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        for n in 1...20 { #expect(model.saveCommand(CustomCommand(name: "meu-\(n)", prompt: "Prompt \(n)"))) }
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.mutate(id) { $0.runtimeInfo = RuntimeSessionInfo(commands: (1...30).map { "agente-\($0)" } + ["meu-1"]) }
        let titles = try suggestions("/", in: model).map { $0.title.resolved(in: Locale(identifier: "pt_BR")) }
        #expect(titles.count { $0.hasPrefix("/meu-") } == 20)
        #expect(titles.count { $0.hasPrefix("/agente-") } == 12)
        #expect(titles.contains("/clear") && titles.contains("/restart"))
        #expect(Set(titles).count == titles.count)
    }

    @Test("um cadastro inválido não é salvo, e um comando em uso não é removido")
    func invalidChangesAreRefused() async throws {
        let model = await TestModel.make()
        let summary = CustomCommand(name: "resumir", prompt: "Resuma.")
        let review = CustomCommand(name: "codereview", prompt: "Revise.", after: [CommandStep(.custom(summary.id))])
        #expect(model.saveCommand(summary))
        #expect(model.saveCommand(review))
        #expect(!model.saveCommand(CustomCommand(name: "clear", prompt: "x")))
        #expect(!model.saveCommand(CustomCommand(name: "Resumir", prompt: "x")))
        #expect(!model.saveCommand(CustomCommand(id: summary.id, name: "resumir", prompt: "x", before: [CommandStep(.custom(review.id))])))
        #expect(!model.removeCommand(summary.id))
        #expect(model.preferences.customCommands == [summary, review])
        #expect(model.removeCommand(review.id))
        #expect(model.removeCommand(summary.id))
    }

    @Test("o formulário explica cada erro e só libera Salvar quando não há nenhum")
    func draftValidation() {
        let summary = CustomCommand(name: "resumir", prompt: "Resuma.")
        var draft = CustomCommandDraft(nil, in: [summary])
        #expect(draft.nameIssue == .emptyName && draft.promptIssue == .emptyPrompt && !draft.isValid)
        draft.name = "/codereview "
        draft.prompt = "Revise."
        #expect(draft.isValid && draft.command.name == "codereview")
        draft.name = "RESUMIR"
        #expect(draft.nameIssue == .repeatedName("RESUMIR") && !draft.isValid)
        draft.name = "restart"
        #expect(draft.nameIssue == .reservedName("restart"))

        var editing = CustomCommandDraft(summary, in: [summary, CustomCommand(name: "b", prompt: "B", before: [CommandStep(.custom(summary.id))])])
        #expect(editing.isValid, "o próprio nome não conta como repetido")
        editing.add(.custom(editing.commands[1].id), to: \.after)
        guard case .cycle? = editing.stepsIssue else { Issue.record("deveria apontar o ciclo"); return }
        #expect(!editing.isValid)
    }

    @Test("se o cadastro mudou com o formulário aberto, a recusa aparece no campo")
    func refusedSaveShowsWhy() async throws {
        let model = await TestModel.make()
        var draft = CustomCommandDraft(nil, in: model.preferences.customCommands)
        draft.name = "resumir"
        draft.prompt = "Resuma."
        #expect(model.saveCommand(CustomCommand(name: "resumir", prompt: "Outro.")))
        #expect(draft.isValid)
        #expect(!model.save(&draft))
        #expect(draft.nameIssue == .repeatedName("resumir") && !draft.isValid)
        draft.name = "resumo"
        #expect(model.save(&draft))
        #expect(model.preferences.customCommands.map(\.name) == ["resumir", "resumo"])
    }

    @Test("as etapas são reordenadas e removidas; as do app ficam sem argumentos")
    func draftSteps() {
        var draft = CustomCommandDraft(nil, in: [])
        draft.add(.app("clear"), to: \.before)
        draft.add(.agent(TestModel.agent, "review"), to: \.before)
        draft.add(.app("compact"), to: \.before)
        let ids = draft.before.map(\.id)
        draft.move(ids[2], by: -1, in: \.before)
        #expect(draft.before.map(\.id) == [ids[0], ids[2], ids[1]])
        draft.move(ids[0], by: -1, in: \.before)
        #expect(draft.before.first?.id == ids[0], "a primeira não sobe")
        draft.remove(ids[2], from: \.before)
        #expect(draft.before.map(\.id) == [ids[0], ids[1]])
        #expect(!draft.before[0].acceptsArguments && draft.before[1].acceptsArguments)
    }

    @Test("o menu de etapas traz os personalizados, os do app permitidos e os anunciados, com o agente de cada um")
    func stepOptions() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        let own = CustomCommand(name: "resumir", prompt: "Resuma."), edited = CustomCommand(name: "codereview", prompt: "Revise.")
        #expect(model.saveCommand(own) && model.saveCommand(edited))
        let id = try #require(model.sessions.selectedSessionID)
        model.sessions.mutate(id) { $0.runtimeInfo = RuntimeSessionInfo(commands: ["review", "clear", "resumir"]) }
        let options = model.commandStepOptions(editing: edited.id)
        #expect(options.custom.map(\.source) == [.custom(own.id)])
        #expect(options.app.map(\.source) == [.app("clear"), .app("compact"), .app("context"), .app("restart")])
        #expect(options.agents.map(\.provider) == [TestModel.agent])
        // O que o app ou um personalizado já trata nunca chegaria ao agente com esse nome.
        #expect(options.agents.first?.options.map(\.source) == [.agent(TestModel.agent, "review")])
    }

    /// As telas da conversa e da lista leem `info`: cada etapa só pode publicar o começo e o fim dela.
    @Test("a sequência publica poucas mudanças por etapa, sem depender do tamanho da resposta")
    func publicationsPerStep() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        let clear = CommandStep(.app("context"))
        #expect(model.saveCommand(CustomCommand(name: "duplo", prompt: "Responda.", before: [clear], after: [clear, clear])))
        let id = try #require(model.sessions.selectedSessionID)
        let projection = try #require(model.sessions.projection(id))
        let counter = Counter()
        counter.watch { _ = projection.info }
        model.sessions.updateDraft(id, "/duplo")
        model.send()
        try await TestModel.waitUntil("sequência concluída") { model.sessions.session(id)?.status == .completed }
        counter.stop()
        #expect(model.sessions.session(id)?.messages.count { $0.step != nil } == 4)
        #expect(counter.count > 0 && counter.count <= 40, "publicações: \(counter.count)")
    }

    @MainActor
    private final class Counter {
        private(set) var count = 0
        private var isOn = true
        func stop() { isOn = false }
        func watch(_ read: @escaping @MainActor () -> Void) {
            withObservationTracking(read) { [weak self] in
                // A mudança chega antes de valer; a próxima leitura precisa do valor novo.
                MainActor.assumeIsolated {
                    guard let self, self.isOn else { return }
                    self.count += 1
                    Task { @MainActor in if self.isOn { self.watch(read) } }
                }
            }
        }
    }
}
