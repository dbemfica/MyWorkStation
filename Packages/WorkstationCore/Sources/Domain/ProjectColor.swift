/// Cor que identifica um projeto local. O valor guardado é estável; a cor exibida vem dos tokens do design system.
public enum ProjectColor: String, Hashable, Sendable, Codable, CaseIterable {
    case blue, orange, green, pink, yellow, purple, teal, red
    case sky, lime, magenta, amber, indigo, mint, brown, gray

    /// Primeira cor que nenhum projeto usa; com todas em uso, a menos usada.
    public static func suggested(for projects: [LocalProject]) -> ProjectColor {
        let uses = Dictionary(grouping: projects.compactMap(\.color), by: { $0 }).mapValues(\.count)
        // `min` devolve o primeiro entre iguais, então a ordem da paleta desempata.
        return allCases.min { uses[$0, default: 0] < uses[$1, default: 0] } ?? .blue
    }
}
