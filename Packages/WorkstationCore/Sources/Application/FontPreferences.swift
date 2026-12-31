import Foundation
import Domain

/// Família tipográfica escolhida nas Configurações. Padrão: a fonte do sistema.
public enum FontFamilyChoice: String, CaseIterable, Hashable, Sendable, Codable {
    case system
    case rounded
    case serif
    case monospaced
}

/// Espaçamento extra entre linhas. `standard` mantém a altura de linha do design system.
public enum LineSpacingChoice: String, CaseIterable, Hashable, Sendable, Codable {
    case standard
    case relaxed
    case spacious

    /// Pontos adicionais somados ao espaçamento entre linhas do estilo base.
    public var extraPoints: Double {
        switch self {
        case .standard: 0
        case .relaxed: 3
        case .spacious: 6
        }
    }
}

/// Preferências de fonte do texto do app. Os valores padrão reproduzem a aparência atual.
public struct FontPreferences: Hashable, Sendable, Codable {
    /// Deslocamento em pontos sobre o tamanho base de cada estilo tipográfico.
    public static let sizeOffsetRange = -2...6

    public var family: FontFamilyChoice
    public var sizeOffset: Int
    public var lineSpacing: LineSpacingChoice

    public init(family: FontFamilyChoice = .system, sizeOffset: Int = 0, lineSpacing: LineSpacingChoice = .standard) {
        self.family = family
        self.sizeOffset = Self.clamp(sizeOffset)
        self.lineSpacing = lineSpacing
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        // Valor desconhecido de família ou espaçamento (ex.: de versão futura) volta ao padrão, sem perder o resto.
        family = (try? c.decode(FontFamilyChoice.self, forKey: .family)) ?? .system
        sizeOffset = Self.clamp(try c.decodeIfPresent(Int.self, forKey: .sizeOffset) ?? 0)
        lineSpacing = (try? c.decode(LineSpacingChoice.self, forKey: .lineSpacing)) ?? .standard
    }

    /// Tamanho em pontos para um estilo cujo tamanho base é `base`.
    public func pointSize(base: Double) -> Double {
        base + Double(Self.clamp(sizeOffset))
    }

    /// Rótulo de um tamanho a partir do corpo do texto. Ex.: "14 pt (padrão)", "16 pt".
    public static func sizeTitle(offset: Int, base: Double) -> AppText {
        let points = Int(FontPreferences(sizeOffset: offset).pointSize(base: base))
        return offset == 0 ? AppText("core.pointsPtDefault", "\(points) pt (padrão)", "\(points)") : .verbatim("\(points) pt")
    }

    private static func clamp(_ value: Int) -> Int {
        min(max(value, sizeOffsetRange.lowerBound), sizeOffsetRange.upperBound)
    }
}
