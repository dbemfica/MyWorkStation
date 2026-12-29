import SwiftUI
import Domain

/// Ritmo da cascata: um atraso curto por item, com teto. A lista longa termina no mesmo tempo que uma curta.
enum EntranceTiming {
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

    func start(count: Int) -> Int {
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

    func shouldEnter(_ key: String, reduceMotion: Bool) -> Bool { !reduceMotion && !shown.contains(key) }

    func markShown(_ key: String) { shown.insert(key) }

    /// Esquece o que não está mais na tela, para o item que sai e volta surgir de novo.
    func keep(_ keys: Set<String>) { shown.formIntersection(keys) }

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
    @State private var appeared = false

    private var isPending: Bool {
        guard !appeared else { return false }
        guard let key else { return !reduceMotion }
        return memory?.shouldEnter(key, reduceMotion: reduceMotion) ?? false
    }

    func body(content: Content) -> some View {
        let isPending = isPending
        content
            .animation(reduceMotion ? nil : .easeOut(duration: Tokens.Motion.entrance).delay(EntranceTiming.delay(order: order))) {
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
