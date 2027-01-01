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
    private var lastViewportWidth: CGFloat?

    /// O que a mudança de largura ainda pode causar, até `settle`.
    private enum Reflow {
        /// Quem lê mais acima: o fim pode aparecer por um instante sem o leitor ter ido a ele.
        case reading
        /// A conversa seguia o fim e ainda não voltou a ele.
        case returning
        /// Voltou ao fim, mas o que está longe da janela ainda pode ser medido de novo e crescer.
        case returned
    }

    private var reflow: Reflow?
    /// Pedidos de volta ao fim por mudança de largura. O limite impede que uma altura que não para de mudar prenda o app.
    static let endRequestLimit = 8
    private var endRequestsLeft = 0
    /// A última medida mostrou que a mudança de largura tirou do fim a conversa que o seguia.
    private(set) var needsEnd = false
    /// A última medida trouxe outra largura: `settle` é devido quando ela parar de mudar.
    private(set) var widthChanged = false
    /// Tempo até `settle`: cobre o que é medido de novo só depois que a largura para de mudar.
    static let widthSettling = Duration.seconds(1)

    /// Deslizar até o fim, em vez de pular, só ao acompanhar um turno em andamento. Abrir a conversa, trocar de
    /// sessão, o compositor crescer e o turno terminado continuam diretos.
    static func glides(isRunning: Bool, nearBottom: Bool, reduceMotion: Bool) -> Bool {
        isRunning && nearBottom && !reduceMotion
    }

    mutating func update(distanceFromBottom: CGFloat, contentHeight: CGFloat, viewportHeight: CGFloat? = nil,
                         viewportWidth: CGFloat? = nil) -> Bool {
        widthChanged = if let viewportWidth, let lastViewportWidth { viewportWidth != lastViewportWidth } else { false }
        lastViewportWidth = viewportWidth
        needsEnd = false
        if widthChanged {
            reflow = following ? .returning : .reading
            endRequestsLeft = Self.endRequestLimit
        } else if reflow == .returning, abs(distanceFromBottom) <= Self.tolerance || endRequestsLeft == 0 {
            reflow = .returned
        }
        // O texto quebra em outras linhas, e a pilha preguiçosa passa por alturas provisórias, até menores que a posição
        // atual. Nenhuma delas diz que o leitor subiu ou que chegou ao fim.
        if reflow == .reading || reflow == .returning {
            if reflow == .returning { requestEnd() }
            movedAway = false
            lastContentHeight = contentHeight
            lastViewportHeight = viewportHeight
            lastDistance = distanceFromBottom
            return following
        }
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
        if reflow == .returned, following, grew, distanceFromBottom > Self.tolerance { requestEnd() }
        return following
    }

    private mutating func requestEnd() {
        guard endRequestsLeft > 0 else { return }
        endRequestsLeft -= 1
        needsEnd = true
    }

    /// O marcador do fim entrou ou saiu da tela. A saída só decide se a última medida já mostrou o leitor
    /// subindo; senão, a próxima diz se foi o conteúdo que cresceu ou o leitor que subiu.
    mutating func setEndVisible(_ visible: Bool) -> Bool {
        endVisible = visible
        if reflow == .reading { return following }
        if visible {
            following = true
        } else if movedAway {
            following = false
        }
        movedAway = false
        return following
    }

    /// O layout assentou na largura nova: vale o que está à vista agora.
    mutating func settle() -> Bool {
        reflow = nil
        following = following || endVisible
        return following
    }
}
