import Foundation

/// Escolhe a versão mais completa de uma barra que cabe na largura, montando só uma por vez. A versão 0 é a
/// mais completa; a última é a que serve quando nenhuma outra cabe.
///
/// Uma versão ainda não medida é tentada: a tela a mostra, mede e informa a largura, e a escolha se ajusta.
public struct ToolbarFit: Equatable, Sendable {
    private struct Width: Equatable, Sendable {
        var value: Double
        /// Deduzida da mudança em outra versão, sem medir esta.
        var isEstimate = false
    }

    /// Folga para arredondamentos da medida.
    private static let tolerance = 0.5

    private var widths: [Width?]
    private var available: Double?
    private var lastMeasured: Int?

    public init(versions: Int) {
        precondition(versions > 0)
        widths = Array(repeating: nil, count: versions)
    }

    public var version: Int {
        guard let available else { return 0 }
        return widths.firstIndex { $0.map { $0.value <= available + Self.tolerance } ?? true } ?? widths.count - 1
    }

    public mutating func setAvailable(_ width: Double) { available = width }

    /// Informa a largura natural da versão mostrada. Quando ela muda (ex.: o cronômetro do ditado), a diferença
    /// vale também para as outras, que têm as mesmas partes; assim a barra não pisca testando cada uma.
    public mutating func setWidth(_ width: Double, of version: Int) {
        if let old = widths[version], !old.isEstimate, old.value != width {
            for other in widths.indices where other != version {
                guard let known = widths[other] else { continue }
                widths[other] = Width(value: known.value + width - old.value, isEstimate: true)
            }
        }
        widths[version] = Width(value: width)
        lastMeasured = version
    }

    /// O conteúdo mudou (modelo, permissão, fonte): só a medida da versão na tela, que se atualiza sozinha, vale.
    public mutating func contentChanged() {
        for version in widths.indices where version != lastMeasured { widths[version] = nil }
    }
}
