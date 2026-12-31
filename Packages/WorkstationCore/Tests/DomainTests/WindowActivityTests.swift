import Testing
import Domain

@Suite("Estado da janela e ritmo da interface")
struct WindowActivityTests {
    @Test("as regras valem na ordem: oculta, encoberta, em foco, visível")
    func classification() {
        #expect(WindowActivity(WindowFacts()) == .focused)
        #expect(WindowActivity(WindowFacts(isAppActive: false)) == .visible)
        #expect(WindowActivity(WindowFacts(isKey: false)) == .visible)
        #expect(WindowActivity(WindowFacts(isUnoccluded: false)) == .covered)
        for facts in [WindowFacts(isAppHidden: true), WindowFacts(isMiniaturized: true), WindowFacts(isOpen: false)] {
            #expect(WindowActivity(facts) == .hidden)
            var covered = facts
            covered.isUnoccluded = false
            #expect(WindowActivity(covered) == .hidden)
        }
    }

    @Test("a mais ativa é a maior")
    func order() {
        #expect([WindowActivity.hidden, .focused, .covered, .visible].max() == .focused)
        #expect(WindowActivity.allCases == [.hidden, .covered, .visible, .focused])
    }

    @Test("só chegar à vista ou ao foco mostra o atrasado de uma vez")
    func catchingUp() {
        var rising: Set<[WindowActivity]> = []
        for old in WindowActivity.allCases { for new in WindowActivity.allCases where new.catchesUp(from: old) { rising.insert([old, new]) } }
        #expect(rising == [[.hidden, .visible], [.hidden, .focused], [.covered, .visible], [.covered, .focused], [.visible, .focused]])
    }

    @Test("tabela de intervalos")
    func table() {
        let a = RefreshPace(.focused), b = RefreshPace(.visible), c = RefreshPace(.covered), d = RefreshPace(.hidden)
        func ms(_ path: KeyPath<RefreshPace, Duration?>) -> [Duration?] { [a, b, c, d].map { $0[keyPath: path] } }
        #expect(ms(\.stream) == [.milliseconds(33), .milliseconds(250), .seconds(1), nil])
        #expect(ms(\.command) == [.milliseconds(50), .milliseconds(250), .seconds(1), nil])
        #expect(ms(\.terminal) == [.milliseconds(50), .milliseconds(250), .seconds(1), nil])
        #expect(ms(\.reveal) == [.milliseconds(400), .milliseconds(800), nil, nil])
        #expect(ms(\.revealIdle) == [.milliseconds(800), .milliseconds(1600), nil, nil])
        #expect(ms(\.elapsed) == [.seconds(1), .seconds(5), nil, nil])
        #expect(ms(\.dictation) == [.seconds(1), .seconds(1), nil, nil])
        #expect(ms(\.dashboardAge) == [.seconds(60), .seconds(60), nil, nil])
        #expect(ms(\.git) == [.seconds(3), .seconds(15), nil, nil])
        #expect(ms(\.dashboard) == [.seconds(60), .seconds(60), nil, nil])
        #expect(ms(\.mirror) == [.seconds(2), .seconds(5), nil, nil])
        #expect([a, b, c, d].map(\.animates) == [true, false, false, false])
    }
}
