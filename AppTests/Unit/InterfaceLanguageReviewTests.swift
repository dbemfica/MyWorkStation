import AppKit
import Foundation
import Testing
import Domain
import Application

/// O idioma muda só as palavras do app: região, nomes de fora e dados salvos ficam como são.
@MainActor
@Suite("Idioma da interface: região, origem e parâmetros")
struct InterfaceLanguageReviewTests {
    private static let english = Locale(identifier: "en_US")
    private static let portuguese = Locale(identifier: "pt_BR")

    /// Interface em português num Mac com região dos Estados Unidos.
    private func portugueseInTheUS() -> Locale {
        InterfaceLocalizer(choice: .portuguese, system: SimulatedSystemLanguage(["en-US"], region: Self.english)).locale
    }

    private func usage() throws -> AppText {
        try #require(TokenFormat.context(TokenUsage(inputTokens: 0, outputTokens: 0, contextTokens: 35_500, contextWindow: 1_250_000)))
    }

    // MARK: Região

    @Test("em português, tokens seguem a região do Mac, e o texto salvo não muda")
    func tokensFollowTheRegion() throws {
        let text = try usage()
        #expect(text.source == "35,5 mil de 1,25 mi tokens (3%)")
        #expect(UIText(text).resolved(in: portugueseInTheUS()) == "35.5 mil de 1.25 mi tokens (3%)")
        #expect(UIText(text).resolved(in: Self.portuguese) == text.source)
    }

    @Test("o valor regional também vale dentro de outro texto")
    func nestedValuesFollowTheRegion() throws {
        let inner = try usage()
        let nested = AppText("content.quoteTitle", "Citação: \(inner)", inner)
        #expect(UIText(nested).resolved(in: portugueseInTheUS()) == "Citação: 35.5 mil de 1.25 mi tokens (3%)")
        let joined = AppText.joined([AppText("common.connect", "Conectar"), inner], separator: " · ")
        #expect(UIText(joined).resolved(in: portugueseInTheUS()) == "Conectar · 35.5 mil de 1.25 mi tokens (3%)")
    }

    @Test("o tempo relativo é contado ao desenhar, também em português")
    func relativeTimeIsCurrent() {
        let old = AppText("common.offlineCachedFrom", "Sem conexão. Dados em cache de antes.", AppText.Argument.relative(Date(timeIntervalSinceNow: -7200)))
        #expect(UIText(old).resolved(in: Self.portuguese) == "Sem conexão. Dados em cache de há 2 horas.")
    }

    // MARK: Parâmetros

    @Test("parâmetro ausente, sobrando ou de outro tipo mostra o texto fonte", arguments: [
        AppText("content.quoteTitle", "Fonte"),
        AppText("content.quoteTitle", "Fonte", "a", "b"),
        AppText("content.quoteTitle", "Fonte", 5),
        AppText("activity.actionCount", "Fonte"),
        AppText("activity.actionCount", "Fonte", "a"),
        AppText("usage.contextTokens", "Fonte", "a", "b"),
        AppText("usage.contextTokens", "Fonte", "a", "b", "c"),
    ])
    func mismatchedArgumentsFallBack(text: AppText) {
        #expect(UIText(text).resolved(in: Self.english) == "Fonte")
    }

    // MARK: Aviso do sistema

    @Test("o aviso de região postado fora da thread principal atualiza o idioma")
    func notificationFromAnotherThread() async throws {
        let system = SimulatedSystemLanguage(["pt-BR"], region: Self.portuguese)
        let localizer = InterfaceLocalizer(choice: .system, system: system)
        system.preferred = ["en-US"]
        let center = system.center
        await Task.detached { center.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil) }.value
        try await TestModel.waitUntil("idioma novo") { localizer.effective == .english }
    }

    // MARK: Origem dos nomes

    @Test("nome de fora igual a um nome do app continua literal", arguments: ["Página inicial.png", "Página ", "Imagem colada"])
    func importedImageKeepsItsName(name: String) {
        let image = Attachment.image(path: "/tmp/x.png", name: name, mediaType: "image/png", byteCount: 1)
        #expect(image.nameText.resolved(in: Self.english) == name)
    }

    @Test("conversa, autor, commit, subagente e tarefa de fora continuam literais")
    func externalNamesStayLiteral() {
        func english(_ text: UIText?) -> String? { text?.resolved(in: Self.english) }
        let agent = ConnectorID("sintetico")
        let channel = Conversation(id: "c", kind: .channel, title: "Canal", detail: "Equipe")
        #expect(english(Conversation(id: "a", kind: .chat, title: "Reunião").titleText) == "Reunião")
        #expect(english(channel.titleText) == "Canal")
        #expect(english(channel.detailText) == "Equipe")
        #expect(english(TeamsMessage(id: "m", conversationID: "c", author: "Desconhecido", text: "").authorText) == "Desconhecido")
        #expect(english(DashboardCommit(id: "1", source: agent, service: "S", project: "P", title: "Sem mensagem", date: .now).titleText) == "Sem mensagem")
        #expect(english(SubagentInfo(id: "s", title: "Subagente", status: .running).titleText) == "Subagente")
        #expect(english(BackgroundTask(id: "t", title: "Tarefa em segundo plano", startedAt: .now).titleText) == "Tarefa em segundo plano")
    }

    @Test("a principal e uma conta chamada Main não se confundem ao trocar o idioma")
    func accountsStayDistinct() throws {
        var book = AgentAccountBook()
        let agent = ConnectorID("sintetico"), main = AgentAccountRef(agent, .main)
        let other = try book.add(to: agent, name: "Main", folder: "/tmp/conta")
        func names(_ locale: Locale) -> [String] { [main, other].map { UIText(book.nameText(of: $0)).resolved(in: locale) } }
        #expect(names(Self.portuguese) == ["Principal", "Main"])
        #expect(names(Self.english) == ["Main (CLI default)", "Main"])
    }

    @Test("o que o app nomeou acompanha o idioma e guarda o português")
    func appNamesAreTranslated() async throws {
        let model = await TestModel.make(connecting: TestModel.agent)
        let id = try #require(model.sessions.selectedSessionID)
        let pasted = Attachment.pastedText("Reunião")
        #expect(pasted.name == "Texto colado: Reunião")
        #expect(pasted.nameText.resolved(in: Self.english) == "Pasted text: Reunião")
        let image = NSImage(size: NSSize(width: 2, height: 2), flipped: false) { NSColor.red.setFill(); $0.fill(); return true }
        model.attachImage(try #require(image.tiffRepresentation), to: id)
        let attached = try #require(model.sessions.session(id)?.draftAttachments.last)
        #expect(attached.name == "Imagem colada")
        #expect(attached.nameText.resolved(in: Self.english) == "Pasted image")
    }
}
