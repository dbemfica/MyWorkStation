import CoreGraphics

/// Decide se o histórico deve seguir o fim da conversa.
/// Quando o conteúdo cresce enquanto o leitor está no fim, a distância aumenta por um instante,
/// até o `scrollTo` acompanhar. Tratar isso como "saiu do fim" faz o estado oscilar duas vezes
/// no mesmo frame, o que o SwiftUI reporta como atualização múltipla de `onScrollGeometryChange`.
struct ScrollFollow {
    static let tolerance: CGFloat = 40

    private var following = true
    /// O marcador do fim está à vista. Vale mais que a distância: a pilha preguiçosa estima a altura das linhas
    /// que não montou, e a distância calculada com ela pode errar em centenas de pontos.
    private var endVisible = false
    /// A distância aumentou sem o conteúdo crescer, com o marcador ainda à vista. Num salto único a medida pode chegar
    /// antes da saída do marcador, sem outra depois; a saída então confirma que o leitor subiu.
    private var movedAway = false
    private var lastDistance: CGFloat?
    private var lastContentHeight: CGFloat?
    private var lastViewportHeight: CGFloat?

    /// Deslizar até o fim, em vez de pular, só ao acompanhar um turno em andamento. Abrir a conversa, trocar de
    /// sessão, o compositor crescer e o turno terminado continuam diretos.
    static func glides(isRunning: Bool, nearBottom: Bool, reduceMotion: Bool) -> Bool {
        isRunning && nearBottom && !reduceMotion
    }

    mutating func update(distanceFromBottom: CGFloat, contentHeight: CGFloat, viewportHeight: CGFloat? = nil) -> Bool {
        let grew = lastContentHeight.map { contentHeight > $0 } ?? false
        // O compositor cresceu e tomou espaço da conversa: não foi o leitor que subiu.
        let lostSpace = if let viewportHeight, let lastViewportHeight { viewportHeight < lastViewportHeight } else { false }
        // A rolagem até o fim ainda está a caminho.
        let approached = lastDistance.map { distanceFromBottom < $0 } ?? false
        let receded = lastDistance.map { distanceFromBottom > $0 } ?? false
        if distanceFromBottom <= Self.tolerance || grew || lostSpace || approached {
            movedAway = false
        } else if endVisible && receded {
            movedAway = true
        }
        lastContentHeight = contentHeight
        lastViewportHeight = viewportHeight
        lastDistance = distanceFromBottom
        following = endVisible || distanceFromBottom <= Self.tolerance || (following && (grew || lostSpace || approached))
        return following
    }

    /// O marcador do fim entrou ou saiu da tela. A saída só decide se a última medida já mostrou o leitor
    /// subindo; senão, a próxima diz se foi o conteúdo que cresceu ou o leitor que subiu.
    mutating func setEndVisible(_ visible: Bool) -> Bool {
        endVisible = visible
        if visible {
            following = true
        } else if movedAway {
            following = false
        }
        movedAway = false
        return following
    }
}
