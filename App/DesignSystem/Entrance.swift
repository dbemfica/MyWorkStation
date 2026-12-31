import SwiftUI
import Domain

/// Ritmo da cascata: um atraso curto por item, com teto. A lista longa termina no mesmo tempo que uma curta.
enum EntranceTiming {
    /// Lista que abre com mais linhas do que isto aparece direto. Com 200 linhas, a cascata custava 11% a mais de CPU ao abrir.
    static let limit = 40

    static func delay(order: Int) -> Double {
        min(Double(max(0, order)) * Tokens.Motion.stagger, Tokens.Motion.staggerMax)
    }
}

/// Onde começa a leva atual de itens novos, para o que chega a uma lista já aberta não esperar a lista toda.
/// Não é observada: é lida e atualizada no corpo sem refazer nada.
@MainActor
final class EntranceBatch {
    private var count = 0
    private var first = 0
    /// Decidido na abertura e fixo depois: trocar de ramo recriaria as linhas e fecharia as abertas.
    private(set) var animates: Bool?

    func start(count: Int) -> Int {
        if animates == nil { animates = count <= EntranceTiming.limit }
        if count != self.count {
            first = min(count, self.count)
            self.count = count
        }
        return first
    }
}

/// Chaves dos itens que a tela já mostrou, para cada um surgir uma vez só: a linha remontada pela rolagem e o que
/// já existia na abertura aparecem direto. Não é observada, para marcar não refazer nada.
@MainActor
final class EntranceMemory {
    private var shown: Set<String> = []
    private var seeded = false
    private var batches: [String: EntranceBatch] = [:]
    private var places: [String: String] = [:]

    /// Leva de uma lista da tela. Fica aqui, e não num `@State` da lista: um objeto novo a cada montagem faria a lista
    /// parecer mudada e ser refeita à toa.
    func batch(of list: String) -> EntranceBatch {
        if let batch = batches[list] { return batch }
        let batch = EntranceBatch()
        batches[list] = batch
        return batch
    }

    /// O que já existia quando a tela abriu. Só a primeira chamada vale.
    func seed(_ keys: () -> some Sequence<String>) {
        guard !seeded else { return }
        seeded = true
        shown.formUnion(keys())
    }

    /// O que chegou enquanto a janela não animava conta como já mostrado.
    func absorb(_ keys: some Sequence<String>) { shown.formUnion(keys) }

    func shouldEnter(_ key: String, reduceMotion: Bool) -> Bool { !reduceMotion && !shown.contains(key) }

    func markShown(_ key: String) { shown.insert(key) }

    /// Esquece o que não está mais na tela, para o item que sai e volta surgir de novo.
    func keep(_ keys: Set<String>) { shown.formIntersection(keys) }

    /// Registra onde o item está; `nil` quando ele está fechado. Só surge quando muda: na primeira vez aparece direto.
    func place(_ item: String, at place: String?) {
        let place = place ?? ""
        if let old = places[item] {
            if old != place { shown.remove(Self.key(item, at: old)) }
        } else if !place.isEmpty {
            shown.insert(Self.key(item, at: place))
        }
        places[item] = place
    }

    static func key(_ item: String, at place: String) -> String { "\(place)/\(item)" }

    /// Para listas curtas: os itens da primeira vez aparecem direto, e depois só surge o que entra.
    func track(_ keys: [String]) {
        seed { keys }
        keep(Set(keys))
    }
}

/// Chaves do cartão do plano. Incluem o turno: o plano do turno seguinte surge de novo.
enum PlanEntrance {
    static func cardKey(_ plan: AgentPlan) -> String { "plan-\(plan.runID?.rawValue ?? "")" }
    static func stepKey(_ plan: AgentPlan, _ index: Int) -> String { "\(cardKey(plan))-\(index)" }
    static func keys(_ plan: AgentPlan) -> [String] { [cardKey(plan)] + plan.steps.indices.map { stepKey(plan, $0) } }
}

/// Painéis que surgem quando a pessoa os abre. Navegar e trocar de sessão com o painel aberto mostram tudo direto.
@MainActor
enum PanelEntrance {
    private static let open = "open"
    static let sidebar = EntranceMemory.key("sidebar", at: open)
    static func side(_ session: SessionID) -> String { EntranceMemory.key("side-\(session)", at: open) }

    static func trackSidebar(isOpen: Bool, in memory: EntranceMemory) { memory.place("sidebar", at: isOpen ? open : nil) }
    static func trackSide(_ session: SessionID, isOpen: Bool, in memory: EntranceMemory) {
        memory.place("side-\(session)", at: isOpen ? open : nil)
    }
}

extension EnvironmentValues {
    /// Memória da tela aberta; sem ela, item com chave aparece direto.
    @Entry var entranceMemory: EntranceMemory?
}

/// Faz um item surgir com fade e uma subida curta. Só o desenho anima: o item já ocupa o lugar dele no layout.
private struct Entrance: ViewModifier {
    /// `nil` para o que surge toda vez que é montado, como as linhas de um grupo que a pessoa abriu.
    let key: String?
    let order: Int
    let lift: CGFloat
    @Environment(\.entranceMemory) private var memory
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.windowPresentation) private var window
    @State private var appeared = false

    private var isStill: Bool { reduceMotion || window?.moves == false }

    private var isPending: Bool {
        guard !appeared else { return false }
        guard let key else { return !isStill }
        return memory?.shouldEnter(key, reduceMotion: isStill) ?? false
    }

    func body(content: Content) -> some View {
        let isPending = isPending
        content
            .animation(isStill ? nil : .easeOut(duration: Tokens.Motion.entrance).delay(EntranceTiming.delay(order: order))) {
                // Acima de zero: transparente por completo, o SwiftUI tira o item do clique e do VoiceOver.
                $0.opacity(isPending ? 0.001 : 1).offset(y: isPending ? lift : 0)
            }
            .onAppear {
                if let key { memory?.markShown(key) }
                appeared = true
            }
    }
}

extension View {
    func entrance(key: String? = nil, order: Int = 0, lift: CGFloat = 6) -> some View {
        modifier(Entrance(key: key, order: order, lift: lift))
    }
}
