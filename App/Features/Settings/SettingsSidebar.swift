import SwiftUI

/// Menu de seções das Configurações, no lugar do painel de sessões.
struct SettingsSidebar: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(UIText(.settingsSettings)).type(Typo.sectionTitle).foregroundStyle(Palette.text)
                .accessibilityAddTraits(.isHeader)
                .padding(.horizontal, Size.space4)
                .padding(.bottom, Size.space4)
                // Mesma altura do cabeçalho dos outros painéis laterais.
                .frame(maxWidth: .infinity, minHeight: 96, alignment: .bottomLeading)
                .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: Size.borderWidth) }
            ScrollView {
                VStack(spacing: Size.space1) {
                    ForEach(SettingsSection.allCases) { section in
                        SettingsSidebarRow(section: section, isSelected: model.settingsSection == section) {
                            model.settingsSection = section
                        }
                    }
                }
                .padding(Size.space2)
            }
        }
        .background(Palette.sidebar)
        .overlay(alignment: .trailing) { Rectangle().fill(Palette.separator).frame(width: Size.borderWidth) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.settingsSettingsSections))
    }
}

private struct SettingsSidebarRow: View {
    let section: SettingsSection
    let isSelected: Bool
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(spacing: Size.space2) {
                Image(systemName: section.symbol).font(.system(size: Size.iconSmall - 2)).frame(width: Size.iconDefault)
                    .accessibilityHidden(true)
                Text(section.title).type(Typo.label).lineLimit(1).minimumScaleFactor(0.8)
                Spacer(minLength: 0)
            }
            .foregroundStyle(isSelected ? Palette.accent : Palette.text)
            .padding(.horizontal, Size.space2)
            .frame(minHeight: Size.controlHeight)
            .background(RoundedRectangle(cornerRadius: Size.radiusControl)
                .fill(isSelected ? Palette.selection : hovering ? Palette.hover : .clear))
            .contentShape(Rectangle())
        }
        .clickableCursor()
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .focusRing()
        .accessibilityLabel(section.title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
