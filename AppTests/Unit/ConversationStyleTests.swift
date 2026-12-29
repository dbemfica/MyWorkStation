import Foundation
import SwiftUI
import Testing
import Application

/// Regras visuais da conversa que não dependem da tela montada.
@MainActor
@Suite("Estilo da conversa")
struct ConversationStyleTests {
    @Test func lineHeightIsExactWithDefaultPreferences() {
        #expect(Typo.answer.lineHeight(for: FontPreferences()) == 25)
        #expect(Typo.question.lineHeight(for: FontPreferences()) == 24)
    }

    /// Quem aumenta a fonte ou o espaçamento em Configurações continua recebendo linhas proporcionais.
    @Test func lineHeightFollowsTheUserPreferences() {
        #expect(Typo.answer.lineHeight(for: FontPreferences(sizeOffset: 3)) == 30)
        #expect(Typo.answer.lineHeight(for: FontPreferences(lineSpacing: .relaxed)) == 28)
    }

    @Test func bodyLineHeightStaysInTheReadableRange() {
        for style in [Typo.answer, Typo.question] {
            #expect((1.55...1.70).contains(style.lineHeight / style.size))
        }
    }

    /// Verde só para o que está em andamento; o turno concluído fica discreto.
    @Test func turnStatusTones() {
        #expect(ConversationTurn.Status.working.tone == .busy)
        #expect(ConversationTurn.Status.completed.tone == .neutral)
        #expect(ConversationTurn.Status.interrupted.tone == .warning)
        #expect(ConversationTurn.Status.failed.tone == .error)
    }

    @Test func inlineStyleKeepsTheTextAndMarksCodeAndLinks() throws {
        let source = "Use `onScrollGeometryChange` e **veja** [guia](https://example.com)"
        let styled = MarkdownInline.styled(MarkdownInline.attributed(source), codeSize: 13)
        #expect(String(styled.characters) == "Use onScrollGeometryChange e veja guia")
        let code = try #require(styled.runs.first { $0.inlinePresentationIntent?.contains(.code) == true })
        #expect(code.swiftUI.foregroundColor == Palette.codeText)
        let strong = try #require(styled.runs.first { $0.inlinePresentationIntent?.contains(.stronglyEmphasized) == true })
        #expect(strong.swiftUI.foregroundColor == Palette.textEmphasis)
        let link = try #require(styled.runs.first { $0.link != nil })
        #expect(link.swiftUI.foregroundColor == Palette.link)
        #expect(link.swiftUI.underlineStyle == .single)
    }

    @Test func localLinksBecomeClickableOnlyWhenAllowed() throws {
        let source = "[Janela ampla](/tmp/exemplo/janela.png)"
        let remote = MarkdownInline.styled(MarkdownInline.attributed(source), codeSize: 13)
        #expect(remote.runs.first { $0.link != nil }?.link?.scheme == nil)

        let conversation = MarkdownInline.styled(MarkdownInline.attributed(source), codeSize: 13, resolveLocalLinks: true)
        let normalized = try #require(conversation.runs.first { $0.link != nil }?.link)
        #expect(normalized.scheme == "file")
        #expect(normalized.path == "/tmp/exemplo/janela.png")
    }
}
