/// O que se sabe de uma janela de conteúdo, sem AppKit.
public struct WindowFacts: Hashable, Sendable {
    public var isAppHidden: Bool
    public var isAppActive: Bool
    public var isMiniaturized: Bool
    /// Está na lista de janelas exibidas. Fica `false` ao fechar.
    public var isOpen: Bool
    /// O sistema diz que alguma parte aparece.
    public var isUnoccluded: Bool
    /// É a janela-chave ou a dona da folha que é chave.
    public var isKey: Bool

    public init(isAppHidden: Bool = false, isAppActive: Bool = true, isMiniaturized: Bool = false, isOpen: Bool = true,
                isUnoccluded: Bool = true, isKey: Bool = true) {
        self.isAppHidden = isAppHidden
        self.isAppActive = isAppActive
        self.isMiniaturized = isMiniaturized
        self.isOpen = isOpen
        self.isUnoccluded = isUnoccluded
        self.isKey = isKey
    }
}

/// Quanto uma janela está à vista. A ordem vai da menos à mais ativa: entre várias janelas, vale a maior.
public enum WindowActivity: Int, Comparable, CaseIterable, Sendable {
    /// App oculto, janela minimizada ou fechada.
    case hidden
    /// Aberta, mas totalmente coberta ou em outro Space.
    case covered
    /// À vista, com o foco em outro lugar.
    case visible
    /// À vista e em uso.
    case focused

    public init(_ facts: WindowFacts) {
        if facts.isAppHidden || facts.isMiniaturized || !facts.isOpen {
            self = .hidden
        } else if !facts.isUnoccluded {
            self = .covered
        } else {
            self = facts.isAppActive && facts.isKey ? .focused : .visible
        }
    }

    /// Alguma parte aparece para a pessoa.
    public var isOnScreen: Bool { self >= .visible }

    public static func < (a: Self, b: Self) -> Bool { a.rawValue < b.rawValue }

    /// Passar para este estado mostra de uma vez o que ficou para trás.
    public func catchesUp(from old: WindowActivity) -> Bool { isOnScreen && self > old }
}
