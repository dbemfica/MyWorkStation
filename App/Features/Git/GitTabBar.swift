import SwiftUI
import Domain

/// Abas de arquivos e commits abertos.
struct GitTabBar: View {
    @Environment(AppModel.self) private var model
    let root: String

    var body: some View {
        let tabs = model.git.openTabs
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(tabs.items) { GitTab(root: root, item: $0, isSelected: $0.id == tabs.selected?.id) }
                }
            }
            .scrollIndicators(.hidden)
            .onChange(of: tabs.selected?.id) { _, id in if let id { proxy.scrollTo(id) } }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.gitOpenTabs))
    }
}

private struct GitTab: View {
    @Environment(AppModel.self) private var model
    let root: String
    let item: GitTabs.Item
    let isSelected: Bool
    @State private var isHovering = false

    var body: some View {
        HStack(spacing: 6) {
            Button { Task { await model.git.show(item, at: root) } } label: {
                HStack(spacing: 6) {
                    switch item {
                    case .change(let change):
                        GitLanguageBadge(name: change.name)
                        Text(change.name).foregroundStyle(isSelected ? Palette.text : Palette.textSecondary)
                        if model.git.hasEdit(item, at: root) {
                            Circle().fill(Palette.accent).frame(width: 6, height: 6)
                        }
                        Text(change.letter).font(.system(size: 10, weight: .semibold, design: .monospaced)).foregroundStyle(change.stateColor)
                    case .revision(let revision):
                        Image(systemName: "smallcircle.filled.circle").font(.system(size: 11)).foregroundStyle(Palette.accent)
                        Text(revision.id.prefix(7)).font(.system(size: 11, design: .monospaced))
                            .foregroundStyle(isSelected ? Palette.text : Palette.textSecondary)
                        if let file = revision.file {
                            Text(file.path.split(separator: "/").last.map(String.init) ?? file.path).foregroundStyle(Palette.textSecondary)
                        }
                    }
                }
                .type(Typo.metadata)
                .lineLimit(1)
                .fixedSize()
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
            }
            .clickableCursor()
            .buttonStyle(.plain)
            .accessibilityLabel(UIText(.gitTabNamed(title: item.title)))
            .accessibilityValue(model.git.hasEdit(item, at: root) ? UIText(.gitUnsavedEdit) : .verbatim(""))
            .accessibilityAddTraits(isSelected ? .isSelected : [])
            Button(UIText(.gitCloseTabNamed(title: item.title)), systemImage: "xmark") { Task { await model.git.close(item, at: root) } }
                .clickableCursor()
                .labelStyle(.iconOnly)
                .buttonStyle(PressFeedbackStyle())
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(Palette.textSecondary)
                .frame(width: 16, height: 16)
                .opacity(isSelected || isHovering ? 1 : 0)
        }
        .padding(.leading, 10)
        .padding(.trailing, 6)
        .frame(maxHeight: .infinity)
        .background(isSelected ? Palette.canvas : isHovering ? Palette.hover : .clear)
        .overlay(alignment: .top) { if isSelected { Rectangle().fill(Palette.accent).frame(height: 2) } }
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.separator).frame(width: 1) }
        .onHover { isHovering = $0 }
        .help(help)
        .id(item.id)
    }

    private var help: UIText {
        switch item {
        case .change(let change): switch change.group {
            case .staged: UIText(.gitTabStaged(path: change.path))
            case .conflict: UIText(.gitTabConflicted(path: change.path))
            case .pending: UIText(.gitTabChanged(path: change.path))
            }
        case .revision(let revision): .verbatim(revision.commit.subject)
        }
    }
}
