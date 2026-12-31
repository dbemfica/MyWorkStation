import SwiftUI
import Domain

extension ProjectColor {
    var label: UIText {
        switch self {
        case .blue: UIText(.commonBlue)
        case .orange: UIText(.commonOrange)
        case .green: UIText(.commonGreen)
        case .pink: UIText(.commonPink)
        case .yellow: UIText(.commonYellow)
        case .purple: UIText(.commonPurple)
        case .teal: UIText(.commonTeal)
        case .red: UIText(.commonRed)
        case .sky: UIText(.commonLightBlue)
        case .lime: UIText(.commonLime)
        case .magenta: UIText(.commonMagenta)
        case .amber: UIText(.commonAmber)
        case .indigo: UIText(.commonIndigo)
        case .mint: UIText(.commonMint)
        case .brown: UIText(.commonBrown)
        case .gray: UIText(.commonGray)
        }
    }

    var color: Color {
        switch self {
        case .blue: Palette.projectBlue
        case .orange: Palette.projectOrange
        case .green: Palette.projectGreen
        case .pink: Palette.projectPink
        case .yellow: Palette.projectYellow
        case .purple: Palette.projectPurple
        case .teal: Palette.projectTeal
        case .red: Palette.projectRed
        case .sky: Palette.projectSky
        case .lime: Palette.projectLime
        case .magenta: Palette.projectMagenta
        case .amber: Palette.projectAmber
        case .indigo: Palette.projectIndigo
        case .mint: Palette.projectMint
        case .brown: Palette.projectBrown
        case .gray: Palette.projectGray
        }
    }
}

/// Cor do projeto ao lado do nome dele. O nome já é lido em voz alta, então o ponto é decorativo.
struct ProjectColorDot: View {
    let color: ProjectColor

    var body: some View {
        Circle().fill(color.color).frame(width: Size.statusDot, height: Size.statusDot).accessibilityHidden(true)
    }
}

/// Seletor de cor do projeto: uma bola por cor, em duas linhas.
struct ProjectColorPicker: View {
    @Binding var selection: ProjectColor?

    private static let columns = Array(repeating: GridItem(.flexible(), spacing: 0), count: 8)

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(UIText(.commonColor)).type(Typo.label).foregroundStyle(Palette.textSecondary)
            LazyVGrid(columns: Self.columns, spacing: Size.space1) {
                ForEach(ProjectColor.allCases, id: \.self) { color in
                    ProjectColorSwatch(color: color, isSelected: selection == color) { selection = color }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.commonProjectColor))
    }
}

private struct ProjectColorSwatch: View {
    let color: ProjectColor
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Circle().fill(color.color)
                .frame(width: 22, height: 22)
                .overlay {
                    if isSelected {
                        Image(systemName: "checkmark").font(.system(size: 11, weight: .bold)).foregroundStyle(Palette.canvas)
                    }
                }
                .padding(Size.space1)
                .overlay { if isSelected { Circle().strokeBorder(Palette.textEmphasis, lineWidth: Size.focusWidth) } }
                .frame(minWidth: Size.controlHeight, minHeight: Size.controlHeight)
                .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .focusRing()
        .help(color.label)
        .accessibilityLabel(UIText { [label = color.label] text in .commonLabelColor(label: text(label)) })
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
