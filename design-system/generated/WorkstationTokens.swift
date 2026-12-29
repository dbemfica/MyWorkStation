// Gerado de tokens.json com gerar_tokens.py. Não edite diretamente.
import SwiftUI

enum WorkstationTokens {
    enum Palette {
        static let canvas = color(0x111116)
        static let rail = color(0x15151C)
        static let sidebar = color(0x15151C)
        static let surface = color(0x202027)
        static let overlay = color(0x202027)
        static let hover = color(0x2A2A33)
        static let separator = color(0x2B2B34)
        static let componentBorder = color(0x45454F)
        static let border = color(0x6F6F7C)
        static let text = color(0xDEDEE3)
        static let textEmphasis = color(0xF4F4F6)
        static let textSecondary = color(0x9A9AA5)
        static let textTertiary = color(0x858590)
        static let accent = color(0x8DE5BF)
        static let accentHover = color(0xA9EED0)
        static let onAccent = color(0x12231B)
        static let focus = color(0x8DE5BF)
        static let selection = color(0x25332F)
        static let recording = color(0xFF7B70)
        static let onRecording = color(0x211717)
        static let success = color(0x8DE5BF)
        static let successSurface = color(0x1D3029)
        static let warning = color(0xE8B96A)
        static let warningSurface = color(0x352D20)
        static let error = color(0xF08080)
        static let errorSurface = color(0x3A2226)
        static let approval = color(0x77B7FF)
        static let approvalSurface = color(0x1C2A3D)
        static let paused = color(0xA5A5B0)
        static let neutralSurface = color(0x292930)
        static let info = color(0x7DD3FC)
        static let input = color(0xB4BCFF)
        static let sourceTeams = color(0xA69CFF)
        static let userBubble = color(0x24242D)
        static let link = color(0x58ACFF)
        static let codeBackground = color(0x292930)
        static let codeText = color(0xEEEEF2)
        static let syntaxKeyword = color(0xD6A2F5)
        static let syntaxString = color(0xA8D99B)
        static let syntaxNumber = color(0xF0B383)
        static let syntaxComment = color(0x9A9AA5)
        static let syntaxType = color(0x82CFE8)
        static let syntaxProperty = color(0x8FBEFF)
        static let workItemTask = color(0xF2CB1D)
        static let workItemBug = color(0xCC293D)
        static let workItemStory = color(0x009CCC)
        static let workItemFeature = color(0x773B93)
        static let workItemEpic = color(0xFF7B00)
        static let projectBlue = color(0x5B9DFF)
        static let projectOrange = color(0xFF9142)
        static let projectGreen = color(0x4CC96B)
        static let projectPink = color(0xFF85B8)
        static let projectYellow = color(0xF5D547)
        static let projectPurple = color(0xB07CFF)
        static let projectTeal = color(0x2FB8AC)
        static let projectRed = color(0xFF5C5C)
        static let projectSky = color(0x6FD3FF)
        static let projectLime = color(0xB4E04A)
        static let projectMagenta = color(0xE05CE0)
        static let projectAmber = color(0xD9A21B)
        static let projectIndigo = color(0x7F86FF)
        static let projectMint = color(0x9BF0CB)
        static let projectBrown = color(0xB98A66)
        static let projectGray = color(0xB8B8C4)

        private static func color(_ rgb: UInt32) -> Color {
            Color(
                .sRGB,
                red: Double((rgb >> 16) & 0xFF) / 255,
                green: Double((rgb >> 8) & 0xFF) / 255,
                blue: Double(rgb & 0xFF) / 255
            )
        }
    }

    enum Size {
        static let space1: CGFloat = 4
        static let space2: CGFloat = 8
        static let space3: CGFloat = 12
        static let space4: CGFloat = 16
        static let space5: CGFloat = 20
        static let space6: CGFloat = 24
        static let space8: CGFloat = 32
        static let space10: CGFloat = 40
        static let radiusControl: CGFloat = 8
        static let radiusSurface: CGFloat = 12
        static let radiusInlineCode: CGFloat = 6
        static let radiusMenu: CGFloat = 10
        static let radiusCodeBlock: CGFloat = 12
        static let radiusCard: CGFloat = 14
        static let radiusComposer: CGFloat = 18
        static let radiusBubble: CGFloat = 20
        static let borderWidth: CGFloat = 1
        static let focusWidth: CGFloat = 2
        static let focusOffset: CGFloat = 3
        static let iconSmall: CGFloat = 16
        static let iconDefault: CGFloat = 20
        static let controlMinHeight: CGFloat = 32
        static let controlHeight: CGFloat = 36
        static let railWidth: CGFloat = 52
        static let railTarget: CGFloat = 36
        static let sessionSidebarWidth: CGFloat = 232
        static let sessionSidebarMinWidth: CGFloat = 200
        static let sessionSidebarMaxWidth: CGFloat = 300
        static let sessionRowHeight: CGFloat = 52
        static let scmSidebarWidth: CGFloat = 312
        static let scmSidebarMinWidth: CGFloat = 240
        static let scmSidebarMaxWidth: CGFloat = 480
        static let scmRowHeight: CGFloat = 28
        static let scmSectionHeight: CGFloat = 32
        static let scmControlHeight: CGFloat = 30
        static let scmStatusBarHeight: CGFloat = 26
        static let windowMinWidth: CGFloat = 720
        static let windowMinHeight: CGFloat = 520
        static let windowDefaultWidth: CGFloat = 1240
        static let windowDefaultHeight: CGFloat = 840
        static let workspaceMinWidth: CGFloat = 400
        static let layoutCompactBelow: CGFloat = 900
        static let layoutWideFrom: CGFloat = 1040
        static let workspacePaddingCompact: CGFloat = 16
        static let workspacePadding: CGFloat = 24
        static let workspacePaddingWide: CGFloat = 32
        static let conversationMaxWidth: CGFloat = 800
        static let conversationMargin: CGFloat = 32
        static let conversationMarginCompact: CGFloat = 20
        static let conversationControl: CGFloat = 32
        static let conversationGap: CGFloat = 12
        static let conversationSectionGap: CGFloat = 24
        static let composerTextMinHeight: CGFloat = 36
        static let composerTextMaxHeight: CGFloat = 192
        static let pickerWidth: CGFloat = 624
        static let pickerMaxHeight: CGFloat = 440
        static let statusDot: CGFloat = 8
        static let workListMaxWidth: CGFloat = 1040
        static let workItemMinHeight: CGFloat = 72
        static let workItemDetailWidth: CGFloat = 624
        static let dashboardMaxWidth: CGFloat = 1312
    }

    struct TypeStyle {
        let size: CGFloat
        let lineHeight: CGFloat
        let weight: Font.Weight
        /// Altura de linha aplicada como total exato, e não como espaço somado entre linhas.
        var isExact = false

        var font: Font { .system(size: size, weight: weight) }
    }

    enum Typography {
        static let windowTitle = TypeStyle(size: 32, lineHeight: 38, weight: .bold)
        static let sectionTitle = TypeStyle(size: 20, lineHeight: 26, weight: .semibold)
        static let composer = TypeStyle(size: 16, lineHeight: 22, weight: .regular)
        static let body = TypeStyle(size: 14, lineHeight: 20, weight: .regular)
        static let bodyEmphasis = TypeStyle(size: 14, lineHeight: 20, weight: .semibold)
        static let label = TypeStyle(size: 13, lineHeight: 18, weight: .semibold)
        static let metadata = TypeStyle(size: 12, lineHeight: 16, weight: .regular)
        static let caption = TypeStyle(size: 11, lineHeight: 15, weight: .regular)
        static let conversationTitle = TypeStyle(size: 18, lineHeight: 24, weight: .semibold, isExact: true)
        static let sessionInfo = TypeStyle(size: 12, lineHeight: 18, weight: .regular, isExact: true)
        static let question = TypeStyle(size: 15, lineHeight: 24, weight: .regular, isExact: true)
        static let answer = TypeStyle(size: 15, lineHeight: 25, weight: .regular, isExact: true)
        static let activity = TypeStyle(size: 14, lineHeight: 21, weight: .regular, isExact: true)
        static let codeBlock = TypeStyle(size: 13, lineHeight: 21, weight: .regular, isExact: true)
        static let markdownH1 = TypeStyle(size: 22, lineHeight: 30, weight: .semibold, isExact: true)
        static let markdownH2 = TypeStyle(size: 19, lineHeight: 27, weight: .semibold, isExact: true)
        static let markdownH3 = TypeStyle(size: 16, lineHeight: 24, weight: .semibold, isExact: true)
    }

    enum Motion {
        static let feedback: Double = 120 / 1_000
        static let transition: Double = 180 / 1_000
        static let entrance: Double = 200 / 1_000
        static let stagger: Double = 40 / 1_000
        static let staggerMax: Double = 320 / 1_000
        static let blockFade: Double = 600 / 1_000
        static let toastStandard: Double = 3600 / 1_000
    }
}
