import SwiftUI
import Domain
import Application

/// Trilho compacto só com ícones. Títulos servem para tooltip e VoiceOver.
struct RailView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        let _ = BodyCounter.hit("RailView")
        let items = model.connectors.railItems.filter { item in
            guard let id = item.connectorID else { return true }
            return model.visibleConnectors.contains { $0.id == id }
        }
        VStack(spacing: Size.space1) {
            Spacer().frame(height: Size.space3)
            if model.preferences.sidebarCollapsed {
                RailButton(title: model.isGitHubDestination ? UIText(.settingsShowPanel) : UIText(.settingsShowSessions), symbol: "sidebar.left", isSelected: false) {
                    model.updatePreferences { $0.sidebarCollapsed = false }
                }
                Divider().overlay(Palette.separator).padding(.horizontal, Size.space2)
            }
            ForEach(items.filter { $0.destination != .settings }) { item in
                RailButton(item: item, badge: badge(for: item), isSelected: model.connectors.destination == item.destination) {
                    model.connectors.navigate(to: item.destination)
                }
            }
            Spacer()
            ForEach(items.filter { $0.destination == .settings }) { item in
                RailButton(item: item, badge: nil, isSelected: model.connectors.destination == item.destination) {
                    model.connectors.navigate(to: item.destination)
                }
            }
        }
        .padding(.horizontal, (Size.railWidth - Size.railTarget) / 2)
        .padding(.bottom, Size.space3)
        .frame(width: Size.railWidth)
        .frame(maxHeight: .infinity)
        .background(Palette.rail)
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.separator).frame(width: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.settingsNavigation))
    }

    private func badge(for item: RailItem) -> RailBadge? {
        let unread = model.unreadCount(for: item.destination)
        if unread > 0, item.destination == .git, model.git.hasConflicts { return .alert(unread) }
        if unread > 0 { return [Destination.inbox, .git].contains(item.destination) ? .count(unread) : .dot(unread) }
        return nil
    }
}

enum RailBadge: Equatable {
    case count(Int)
    /// Contagem em vermelho: há algo que impede seguir, como um conflito do Git.
    case alert(Int)
    case dot(Int)
}

struct RailButton: View {
    let title: UIText
    let symbol: String
    var brandMark: String?
    var badge: RailBadge?
    var isOffline = false
    /// No Git a contagem é de arquivos; nas outras, de itens não lidos.
    var countsFiles = false
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    init(item: RailItem, badge: RailBadge?, isSelected: Bool, action: @escaping () -> Void) {
        self.title = UIText(item.title)
        self.symbol = item.symbol
        self.brandMark = item.brandMark
        self.badge = badge
        self.isOffline = item.isOffline
        self.countsFiles = item.destination == .git
        self.isSelected = isSelected
        self.action = action
    }

    init(title: UIText, symbol: String, isSelected: Bool, action: @escaping () -> Void) {
        self.title = title
        self.symbol = symbol
        self.isSelected = isSelected
        self.action = action
    }

    /// Nome estável (título); contagem e offline vão no valor, lido pelo VoiceOver após o nome.
    var accessibleName: UIText { title }

    var accessibleValue: UIText {
        var parts: [UIText] = []
        switch badge {
        case .count(let n): parts.append(countsFiles ? UIText(.railChangedFiles(n: n)) : UIText(.railUnread(n: n)))
        case .alert(let n): parts.append(UIText(.railChangedFilesConflict(n: n)))
        case .dot(let n): parts.append(UIText(.railUpdates(n: n)))
        case nil: break
        }
        if isOffline { parts.append(UIText(.railOffline)) }
        return .joined(parts, separator: ", ")
    }

    var body: some View {
        Button(action: action) {
            icon
                .foregroundStyle(Palette.text)
                .frame(width: Size.railTarget, height: Size.railTarget)
                .background(RoundedRectangle(cornerRadius: 10).fill(isSelected ? Palette.selection : hovering ? Palette.hover : .clear))
                .overlay(alignment: .topTrailing) { badgeView }
                .overlay(alignment: .bottomTrailing) {
                    if isOffline {
                        Image(systemName: "wifi.slash").font(.system(size: 8, weight: .bold)).foregroundStyle(Palette.warning)
                            .padding(2).background(Circle().fill(Palette.rail)).offset(x: 2, y: 2)
                    }
                }
                .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .focusRing(radius: 10)
        .help(isOffline ? UIText { [title] text in .railTitleOffline(title: text(title)) } : title)
        .accessibilityLabel(accessibleName)
        .accessibilityValue(accessibleValue)
        .accessibilityAddTraits(isSelected ? [.isSelected] : [])
    }

    @ViewBuilder private var icon: some View {
        if let brandMark {
            Image(appAsset: brandMark)
                .renderingMode(.template)
                .resizable()
                .scaledToFit()
                .frame(width: Size.iconDefault, height: Size.iconDefault)
        } else {
            Image(systemName: symbol)
                .font(.system(size: Size.iconDefault, weight: .regular))
        }
    }

    @ViewBuilder private var badgeView: some View {
        switch badge {
        case .count(let n): number(n, color: Palette.text, fill: Palette.neutralSurface)
        case .alert(let n): number(n, color: Palette.onRecording, fill: Palette.error)
        case .dot:
            Circle().fill(Palette.accent).frame(width: 9, height: 9)
                .overlay(Circle().strokeBorder(Palette.rail, lineWidth: 2))
                .offset(x: -6, y: 7)
                .accessibilityHidden(true)
        case nil:
            EmptyView()
        }
    }

    private func number(_ n: Int, color: Color, fill: Color) -> some View {
        Text("\(min(n, 99))")
            .font(.system(size: 9, weight: .bold))
            .foregroundStyle(color)
            .padding(.horizontal, 4)
            .frame(minWidth: 15, minHeight: 15)
            .background(Capsule().fill(fill))
            .overlay(Capsule().strokeBorder(Palette.rail, lineWidth: 2))
            .offset(x: 4, y: -2)
            .accessibilityHidden(true)
    }
}
