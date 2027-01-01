import Foundation
import Testing
import Domain

/// A consulta rápida ao catálogo precisa dar o mesmo resultado da consulta do sistema, sem recorrer a ela.
@Suite("Consulta ao catálogo da interface")
struct InterfaceCatalogTests {
    @Test("igual à consulta do sistema, com e sem parâmetros", arguments: ["pt_BR", "en_US", "en_BR", "pt_PT"])
    func matchesTheSystem(identifier: String) {
        let locale = Locale(identifier: identifier)
        var resources: [LocalizedStringResource] = [.sessionNewSession, .commonConnect, .contentQuoteTitle(text: "100% %@ {x} **b**"),
                                                    .contentPlaceUser(name: ""), .sessionReferenceMore(reference: "A %1$@", count: "2")]
        resources += [0, 1, 2, 21, 1234, 1_000_000].map { .activityActionCount(count: $0) }
        let slow = InterfaceCatalog.slowLookups.withLock { $0 }
        for resource in resources {
            var native = resource
            native.locale = locale
            #expect(UIText(resource).resolved(in: locale) == String(localized: native))
        }
        #expect(InterfaceCatalog.slowLookups.withLock { $0 } == slow)
    }

    @Test("texto do pacote com contagem, valor aninhado, tokens e porcentagem")
    func packageText() {
        let english = Locale(identifier: "en_US"), portuguese = Locale(identifier: "pt_BR")
        func text(_ count: Int) -> UIText { UIText(AppText("activity.actionCount", "fonte \(count)", AppText.Argument.count(count))) }
        #expect([0, 1, 2].map { text($0).resolved(in: english) } == ["0 actions", "1 action", "2 actions"])
        // Em português vale o texto que veio junto, igual ao salvo.
        #expect(text(2).resolved(in: portuguese) == "fonte 2")
        let nested = AppText("content.quoteTitle", "Citação: x", AppText("common.connect", "Conectar"))
        #expect(UIText(nested).resolved(in: english) == "Quote: Connect")
        #expect(UIText(AppText("content.quoteTitle", "Citação: 50% %@", "50% %@")).resolved(in: english) == "Quote: 50% %@")
        #expect(UIText(AppText("chave.que.nao.existe", "Texto fonte")).resolved(in: english) == "Texto fonte")
    }
}
