import SwiftUI

/// Seção das Configurações: cabeçalho e grupos, com rolagem própria.
struct SettingsPage<Actions: View, Content: View>: View {
    let title: String
    let subtitle: String
    let padding: CGFloat
    @ViewBuilder var actions: Actions
    @ViewBuilder var content: Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: Size.space6) {
                ViewHeader(title: title, subtitle: subtitle) { actions }
                    .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: Size.borderWidth) }
                content
            }
            .frame(maxWidth: Size.conversationMaxWidth, alignment: .leading)
            .padding(padding)
            .frame(maxWidth: .infinity)
        }
    }
}

extension SettingsPage where Actions == EmptyView {
    init(title: String, subtitle: String, padding: CGFloat, @ViewBuilder content: () -> Content) {
        self.init(title: title, subtitle: subtitle, padding: padding, actions: { EmptyView() }, content: content)
    }
}

/// Lista agrupada com título e nota opcionais.
struct SettingsGroup<Content: View>: View {
    var title: String?
    var note: String?
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            if let title {
                Text(title).type(Typo.bodyEmphasis).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
            }
            GroupedList { content }
            if let note { SettingsNote(text: note) }
        }
    }
}

struct SettingsNote: View {
    let text: String
    var body: some View {
        Text(text).type(Typo.caption).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
    }
}

extension View {
    /// Respiro das linhas dentro de um `SettingsGroup`.
    func settingsRowPadding() -> some View {
        padding(.horizontal, Size.space4)
            .padding(.vertical, Size.space3)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Linha de preferência: nome e explicação à esquerda, controle à direita.
struct SettingsRow<Control: View>: View {
    let title: String
    var detail: String?
    @ViewBuilder var control: Control

    var body: some View {
        HStack(spacing: Size.space4) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(title).type(Typo.body).foregroundStyle(Palette.text)
                if let detail { SettingsNote(text: detail) }
            }
            .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            control
        }
        .settingsRowPadding()
        .frame(minHeight: Size.sessionRowHeight)
    }
}

struct SettingsToggle: View {
    let title: String
    var detail: String?
    @Binding var isOn: Bool

    var body: some View {
        SettingsRow(title: title, detail: detail) {
            Toggle(title, isOn: $isOn)
                .clickableCursor()
                .toggleStyle(.switch)
                .labelsHidden()
                .accessibilityLabel(title)
        }
    }
}

struct SettingsPicker<Value: Hashable, Options: View>: View {
    let title: String
    var detail: String?
    @Binding var selection: Value
    @ViewBuilder var options: Options

    var body: some View {
        SettingsRow(title: title, detail: detail) {
            Picker(title, selection: $selection) { options }
                .clickableCursor()
                .pickerStyle(.menu)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel(title)
        }
    }
}
