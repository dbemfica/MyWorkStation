import Foundation
import SwiftUI
import Testing
import Domain
@testable import Application

/// Surgimento dos blocos, rolagem ao seguir o fim e ações sobre uma resposta que a tela ainda não mostrou inteira.
@MainActor
@Suite("Resposta fluida")
struct FluidStreamingTests {
    private let message = UUID()

    @Test("cada bloco novo surge uma vez; a linha remontada e o bloco que cresce não repetem")
    func blocksFadeOnce() {
        let memory = BlockFadeMemory()
        #expect(memory.shouldFade(message, block: 0, reduceMotion: false))
        memory.markShown(message, block: 0)
        #expect(!memory.shouldFade(message, block: 0, reduceMotion: false))
        #expect(memory.shouldFade(message, block: 1, reduceMotion: false))
        memory.markShown(message, block: 1)
        memory.markShown(message, block: 0)
        #expect(!memory.shouldFade(message, block: 1, reduceMotion: false))
        #expect(memory.shouldFade(UUID(), block: 0, reduceMotion: false))
    }

    @Test("o que já existia quando a conversa abriu não surge, e o que chega depois surge")
    func historyDoesNotFade() {
        let memory = BlockFadeMemory()
        let complete = UUID(), streaming = UUID(), empty = UUID()
        memory.seed([complete: nil, streaming: "Um\n\nDois", empty: ""])
        #expect(!memory.shouldFade(complete, block: 7, reduceMotion: false))
        #expect(!memory.shouldFade(streaming, block: 1, reduceMotion: false))
        #expect(memory.shouldFade(streaming, block: 2, reduceMotion: false))
        #expect(memory.shouldFade(empty, block: 0, reduceMotion: false))
        #expect(memory.shouldFade(message, block: 0, reduceMotion: false))
        // Semear de novo não apaga o que já foi mostrado.
        memory.markShown(message, block: 0)
        memory.seed([message: ""])
        #expect(!memory.shouldFade(message, block: 0, reduceMotion: false))
    }

    @Test("Reduzir Movimento não tem surgimento")
    func reduceMotionDoesNotFade() {
        #expect(!BlockFadeMemory().shouldFade(message, block: 0, reduceMotion: true))
    }

    @Test("a rolagem só desliza com o turno em andamento, o leitor no fim e movimento permitido")
    func scrollGlidesOnlyWhileFollowing() {
        #expect(ScrollFollow.glides(isRunning: true, nearBottom: true, reduceMotion: false))
        #expect(!ScrollFollow.glides(isRunning: false, nearBottom: true, reduceMotion: false))
        #expect(!ScrollFollow.glides(isRunning: true, nearBottom: false, reduceMotion: false))
        #expect(!ScrollFollow.glides(isRunning: true, nearBottom: true, reduceMotion: true))
    }

    @Test("o desenho persegue só o avanço que veio de conteúdo novo")
    func drawingFollowsArmedAdvance() {
        let glide = DrawnGlide()
        glide.moved(to: 100, viewport: 600)
        glide.moved(to: 150, viewport: 600)
        #expect(glide.travelled == 0, "avanço sem novidade não desliza")
        glide.arm()
        glide.moved(to: 150, viewport: 600)
        #expect(glide.travelled == 0)
        glide.moved(to: 230, viewport: 600)
        #expect(glide.travelled == 80)
        glide.moved(to: 260, viewport: 600)
        #expect(glide.travelled == 80, "cada novidade desliza uma vez")
        glide.arm()
        glide.moved(to: 2_000, viewport: 600)
        #expect(glide.travelled == 380, "no máximo meia tela")
        glide.arm()
        glide.moved(to: nil, viewport: 600)
        glide.moved(to: 2_500, viewport: 600)
        glide.moved(to: 2_600, viewport: 600)
        #expect(glide.travelled == 380, "quem subiu para ler e voltou não vê deslize atrasado")
    }

    @Test("o deslize começa na posição anterior e termina na nova")
    func drawnOffsetEndsAtRest() {
        var effect = DrawnOffset(target: 80, current: 80)
        effect.animatableData = 0
        #expect(effect.effectValue(size: .zero) == ProjectionTransform(CGAffineTransform(translationX: 0, y: 80)))
        effect.animatableData = 80
        #expect(effect.effectValue(size: .zero) == ProjectionTransform(.identity))
    }

    @Test("copiar e ouvir usam o texto inteiro, mesmo com a tela atrasada")
    func actionsUseTheFullText() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        var copied: String?
        let voice = Voice()
        model.conversationActions = ConversationActions(copy: { copied = $0; return true }, speech: voice)
        model.sessions.revealPacing = RevealPacing(interval: .seconds(60), idle: .seconds(60))
        let selection = AgentSelection(providerID: TestModel.agent, modelID: "sintetico")
        var session = AgentSession(title: "Sessão", project: "P", selection: selection, status: .running)
        session.messages = [Message(role: .agent, text: "Início", state: .streaming, selection: selection)]
        model.sessions.restore(sessions: [session], selected: session.id, favorites: [])
        let timeline = try #require(model.sessions.projection(session.id)?.timeline)
        let answer = session.messages[0].id
        model.sessions.mutate(session.id, .stream(message: answer, activities: [])) { $0.messages[0].text += " e o resto" }
        let shown = try #require(timeline.message(answer)?.shown)
        #expect(shown.text == "Início")

        model.copyMessage(shown, in: session.id)
        #expect(copied == "Início e o resto")
        model.toggleSpeech(shown, in: session.id)
        #expect(voice.text == "Início e o resto")
    }

    private final class Voice: ConversationSpeech {
        var text: String?
        func speak(_ text: String, completion: @escaping @MainActor () -> Void) -> Bool { self.text = text; return true }
        func stop() {}
    }
}
