import SwiftUI
import Domain

typealias Tokens = WorkstationTokens
typealias Palette = WorkstationTokens.Palette
typealias Size = WorkstationTokens.Size
typealias Typo = WorkstationTokens.Typography

extension View {
    /// Aplica um estilo tipográfico do design system (tamanho, peso e altura de linha).
    func type(_ style: WorkstationTokens.TypeStyle, monospaced: Bool = false) -> some View {
        modifier(TypeStyled(style: style, monospaced: monospaced))
    }

    /// Anel de foco de 2 pt com afastamento, visível apenas com foco de teclado.
    func focusRing(radius: CGFloat = Size.radiusControl) -> some View { modifier(FocusRing(radius: radius)) }

    func surface(radius: CGFloat = Size.radiusSurface, fill: Color = Palette.surface) -> some View {
        modifier(SurfaceStyle(radius: radius, fill: fill))
    }
}

/// Superfície com contorno discreto, reforçado em Aumentar Contraste.
private struct SurfaceStyle: ViewModifier {
    let radius: CGFloat
    let fill: Color
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        content
            .background(RoundedRectangle(cornerRadius: radius).fill(fill))
            .overlay(RoundedRectangle(cornerRadius: radius)
                .strokeBorder(contrast == .increased ? Palette.border : Palette.separator, lineWidth: Size.borderWidth))
    }
}

/// Balão da pergunta: aparência de vidro sem desfoque em tempo real, ou superfície opaca em Reduzir Transparência.
struct BubbleSurface: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: Size.radiusBubble)
        content
            .background(shape.fill(reduceTransparency ? Palette.userBubble : Color.white.opacity(0.07)))
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Palette.border, lineWidth: Size.borderWidth)
                } else {
                    // Realce leve no alto à esquerda.
                    shape.strokeBorder(LinearGradient(colors: [.white.opacity(0.22), .white.opacity(0.16)],
                                                      startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: Size.borderWidth)
                }
            }
    }
}

/// Resposta ao clique dos botões sem moldura própria.
struct PressFeedbackStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct FocusRing: ViewModifier {
    let radius: CGFloat
    @Environment(\.isFocused) private var isFocused
    func body(content: Content) -> some View {
        content.overlay(
            RoundedRectangle(cornerRadius: radius + Size.focusOffset)
                .strokeBorder(Palette.focus, lineWidth: Size.focusWidth)
                .padding(-Size.focusOffset)
                .opacity(isFocused ? 1 : 0)
        )
    }
}

/// `interrupt` ocupa o lugar da ação primária enquanto há algo em andamento para interromper.
enum WSButtonVariant { case primary, secondary, quiet, destructive, interrupt, link }

struct WSButtonStyle: ButtonStyle {
    var variant: WSButtonVariant = .secondary
    var isSelected = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        StyledButton(configuration: configuration, variant: variant, isSelected: isSelected, isEnabled: isEnabled)
    }

    private struct StyledButton: View {
        let configuration: Configuration
        let variant: WSButtonVariant
        let isSelected: Bool
        let isEnabled: Bool
        @State private var hovering = false
        @Environment(\.accessibilityReduceMotion) private var reduceMotion

        var body: some View {
            configuration.label
                .type(Typo.label)
                .labelStyle(WSLabelStyle())
                .foregroundStyle(foreground)
                .padding(.horizontal, variant == .link ? Size.space1 : Size.space3)
                .frame(minHeight: variant == .link ? nil : Size.controlHeight)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(background))
                .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(border, lineWidth: Size.borderWidth))
                .opacity(isEnabled ? 1 : 0.48)
                .contentShape(RoundedRectangle(cornerRadius: Size.radiusControl))
                .clickableCursor()
                .onHover { hovering = $0 }
                .focusRing()
                .animation(reduceMotion ? nil : .easeOut(duration: Tokens.Motion.feedback), value: hovering)
        }

        var foreground: Color {
            switch variant {
            case .primary: Palette.onAccent
            case .destructive, .interrupt: Palette.error
            case .link: Palette.accent
            default: isSelected ? Palette.accent : Palette.text
            }
        }
        var background: Color {
            switch variant {
            case .primary: hovering && isEnabled ? Palette.accentHover : Palette.accent
            case .interrupt: Palette.errorSurface
            case .link: .clear
            default:
                if configuration.isPressed { Palette.hover }
                else if isSelected { Palette.selection }
                else if hovering && isEnabled { Palette.hover }
                else { .clear }
            }
        }
        var border: Color {
            switch variant {
            case .primary: Palette.accent
            case .interrupt: Palette.error.opacity(hovering && isEnabled ? 1 : 0.5)
            case .quiet, .link: .clear
            default: isSelected ? Palette.focus.opacity(0.6) : Palette.border.opacity(0.7)
            }
        }
    }
}

struct WSLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: Size.space2) {
            configuration.icon.font(.system(size: Size.iconSmall - 2, weight: .medium))
            configuration.title
        }
    }
}

/// Botão só com ícone: nome acessível, tooltip e alvo de 36 pt.
struct IconButton: View {
    let symbol: String
    let label: UIText
    var size: CGFloat = Size.controlHeight
    var iconSize: CGFloat = Size.iconSmall
    var tint: Color = Palette.textSecondary
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: iconSize, weight: .regular))
                .foregroundStyle(tint)
                .frame(width: size, height: size)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(hovering ? Palette.hover : .clear))
                .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(PressFeedbackStyle())
        .onHover { hovering = $0 }
        .focusRing()
        .help(label)
        .accessibilityLabel(label)
    }
}

enum Tone { case neutral, good, busy, warning, error, approval, paused }

extension Tone {
    var foreground: Color {
        switch self {
        case .neutral: Palette.textSecondary
        case .good: Palette.success
        case .busy: Palette.accent
        case .warning: Palette.warning
        case .error: Palette.error
        case .approval: Palette.approval
        case .paused: Palette.paused
        }
    }
    /// Tom na conversa: um resultado normal fica cinza, para o verde marcar só o que está em andamento.
    var calm: Tone { self == .good ? .neutral : self }
    var surface: Color {
        switch self {
        case .neutral, .paused: Palette.neutralSurface
        case .good, .busy: Palette.successSurface
        case .warning: Palette.warningSurface
        case .approval: Palette.approvalSurface
        case .error: Palette.errorSurface
        }
    }
}

/// Indicador de estado com forma própria por tom (não depende só de cor).
struct StatusGlyph: View {
    let symbol: String
    let tone: Tone
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 11, weight: .bold))
            .foregroundStyle(tone.foreground)
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }
}

struct Pill: View {
    let text: UIText
    var symbol: String?
    var tone: Tone = .neutral
    var body: some View {
        HStack(spacing: Size.space1) {
            if let symbol { Image(systemName: symbol).font(.system(size: 10, weight: .bold)) }
            Text(text)
        }
        .type(Typo.caption)
        .foregroundStyle(tone.foreground)
        .padding(.horizontal, Size.space2)
        .padding(.vertical, 3)
        .background(Capsule().fill(tone.surface))
        .overlay(Capsule().strokeBorder(Palette.separator, lineWidth: 1))
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

struct ViewHeader<Actions: View>: View {
    let title: UIText
    let subtitle: UIText
    @ViewBuilder var actions: Actions

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            HStack(alignment: .firstTextBaseline, spacing: Size.space3) {
                Text(title).type(Typo.windowTitle).foregroundStyle(Palette.text)
                    .accessibilityAddTraits(.isHeader)
                Spacer(minLength: Size.space3)
                HStack(spacing: Size.space2) { actions }
            }
            Text(subtitle).type(Typo.body).foregroundStyle(Palette.textSecondary)
        }
        .padding(.bottom, Size.space5)
    }
}

extension ViewHeader where Actions == EmptyView {
    init(title: UIText, subtitle: UIText) { self.init(title: title, subtitle: subtitle) { EmptyView() } }
}

/// Filtros segmentados do protótipo (`.filters .button[aria-pressed]`).
struct SegmentedFilters<Value: Hashable>: View {
    let options: [(Value, UIText)]
    @Binding var selection: Value
    var body: some View {
        HStack(spacing: Size.space2) {
            ForEach(options, id: \.0) { value, label in
                Button(label) { selection = value }
                    .buttonStyle(WSButtonStyle(variant: .secondary, isSelected: selection == value))
                    .accessibilityAddTraits(selection == value ? .isSelected : [])
            }
        }
        .padding(.bottom, Size.space3)
    }
}

/// Linha de lista (`.list-row`): ícone, título, detalhe, acessório e chevron.
struct ListRow<Accessory: View>: View {
    var symbol: String?
    var symbolTint: Color = Palette.textSecondary
    let title: UIText
    var detail: UIText?
    var isCurrent = false
    var showsChevron = true
    /// Bolinha da cor do projeto, antes do ícone.
    var projectColor: ProjectColor?
    /// Guarda o lugar da bolinha na linha sem cor, para alinhar os ícones da lista.
    var reservesProjectColor = false
    @ViewBuilder var accessory: Accessory
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        // O acessório fica fora do botão da linha para que seus controles sejam
        // alcançáveis por teclado, VoiceOver e clique próprios.
        HStack(spacing: Size.space3) {
            Button(action: action) {
                HStack(spacing: Size.space3) {
                    if let projectColor {
                        ProjectColorDot(color: projectColor)
                    } else if reservesProjectColor {
                        Color.clear.frame(width: Size.statusDot, height: Size.statusDot)
                    }
                    if let symbol {
                        Image(systemName: symbol).font(.system(size: Size.iconSmall)).foregroundStyle(symbolTint).frame(width: 20)
                    }
                    VStack(alignment: .leading, spacing: Size.space1) {
                        Text(title).type(Typo.bodyEmphasis).foregroundStyle(Palette.text).lineLimit(2)
                        if let detail { Text(detail).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(2) }
                    }
                    Spacer(minLength: Size.space2)
                }
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .focusRing(radius: 0)
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
            accessory
            if showsChevron {
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).foregroundStyle(Palette.textSecondary)
                    .accessibilityHidden(true)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(isCurrent ? Palette.selection : hovering ? Palette.hover : .clear)
        .onHover { hovering = $0 }
    }
}

extension ListRow where Accessory == EmptyView {
    init(symbol: String? = nil, title: UIText, detail: UIText? = nil, isCurrent: Bool = false, projectColor: ProjectColor? = nil,
         reservesProjectColor: Bool = false, action: @escaping () -> Void) {
        self.init(symbol: symbol, title: title, detail: detail, isCurrent: isCurrent, projectColor: projectColor,
                  reservesProjectColor: reservesProjectColor, accessory: { EmptyView() }, action: action)
    }
}

/// Lista agrupada (`.list`): superfície com divisórias entre linhas.
struct GroupedList<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) {
            Group(subviews: content) { subviews in
                ForEach(Array(subviews.enumerated()), id: \.offset) { index, subview in
                    if index > 0 { Divider().overlay(Palette.separator) }
                    subview
                }
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: Size.radiusSurface))
        .surface()
    }
}

struct EmptyState: View {
    let message: UIText
    var detail: UIText?
    var symbol: String?
    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            if let symbol { Image(systemName: symbol).font(.system(size: Size.iconDefault)).foregroundStyle(Palette.textSecondary) }
            Text(message).type(Typo.body).foregroundStyle(Palette.textSecondary)
            if let detail { Text(detail).type(Typo.metadata).foregroundStyle(Palette.textSecondary) }
        }
        .padding(.vertical, 15)
        .padding(.horizontal, 2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}

/// Aviso no contexto (erro, espera, sucesso), com ícone e texto além da cor.
struct InlineNotice<Actions: View>: View {
    let tone: Tone
    let title: UIText
    var detail: UIText?
    @ViewBuilder var actions: Actions

    var symbol: String {
        switch tone {
        case .error: "exclamationmark.triangle.fill"
        case .warning, .busy: "clock.fill"
        case .good: "checkmark.circle.fill"
        case .approval: "hand.raised.fill"
        case .paused: "pause.circle.fill"
        case .neutral: "info.circle.fill"
        }
    }

    var body: some View {
        HStack(alignment: .top, spacing: Size.space3) {
            Image(systemName: symbol).foregroundStyle(tone.foreground).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(title).type(Typo.bodyEmphasis).foregroundStyle(tone.foreground)
                if let detail { Text(detail).type(Typo.metadata).foregroundStyle(Palette.text) }
            }
            Spacer(minLength: Size.space2)
            actions
        }
        .padding(Size.space3)
        .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(tone.surface))
        .accessibilityElement(children: .contain)
    }
}

extension InlineNotice where Actions == EmptyView {
    init(tone: Tone, title: UIText, detail: UIText? = nil) {
        self.init(tone: tone, title: title, detail: detail) { EmptyView() }
    }
}

struct ToastView: View {
    let message: UIText
    var tone: Tone = .good

    var body: some View {
        HStack(spacing: Size.space2) {
            // O sucesso já é o padrão; os outros tons ganham um símbolo, para não depender só da cor.
            if tone != .good { Image(systemName: symbol).foregroundStyle(tone.foreground).accessibilityHidden(true) }
            Text(message)
        }
        .type(Typo.body)
        .foregroundStyle(Palette.textEmphasis)
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 10).fill(tone.surface))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(tone.foreground.opacity(0.4)))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.updatesFrequently)
    }

    private var symbol: String {
        switch tone {
        case .error: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        default: "info.circle.fill"
        }
    }
}

/// Campo de texto com rótulo persistente (placeholder não substitui o rótulo).
/// Campo de credencial: o texto digitado fica oculto e o valor salvo nunca volta para a tela.
struct SecretField: View {
    let label: UIText
    var help: UIText?
    let placeholder: UIText
    let isSaved: Bool
    let identifier: String
    @Binding var text: String
    var onCommit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: Size.space2) {
                Text(label).type(Typo.label).foregroundStyle(Palette.textSecondary)
                if isSaved { Pill(text: UIText(.commonSavedInKeychain), symbol: "lock", tone: .good) }
            }
            SecureField(isSaved ? UIText(.commonEnterAnotherOneToReplaceIt) : placeholder, text: $text)
                .textFieldStyle(.plain)
                .type(Typo.body)
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 10)
                .frame(minHeight: Size.controlHeight)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.border.opacity(0.7)))
                .focusRing()
                .onSubmit(onCommit)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
            if let help { Text(help).type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true) }
        }
    }
}

struct LabeledField: View {
    let label: UIText
    var help: UIText?
    let placeholder: UIText
    /// Só do campo: no conjunto, o rótulo também o receberia.
    var identifier = ""
    @Binding var text: String
    var onCommit: () -> Void = {}

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).type(Typo.label).foregroundStyle(Palette.textSecondary)
            TextField(placeholder, text: $text)
                .textFieldStyle(.plain)
                .type(Typo.body)
                .foregroundStyle(Palette.text)
                .padding(.horizontal, 10)
                .frame(minHeight: Size.controlHeight)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).strokeBorder(Palette.border.opacity(0.7)))
                .focusRing()
                .onSubmit(onCommit)
                .accessibilityLabel(label)
                .accessibilityIdentifier(identifier)
            if let help { Text(help).type(Typo.caption).foregroundStyle(Palette.textSecondary) }
        }
    }
}

struct SectionTitle: View {
    let text: UIText
    var body: some View {
        Text(text).type(Typo.sectionTitle).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
    }
}
