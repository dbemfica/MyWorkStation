import SwiftUI
import Domain
import Application

/// Entrada (`inboxView`): atribuições, revisões, menções e publicações das integrações.
struct InboxView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let padding: CGFloat

    var body: some View {
        @Bindable var bindable = model
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                ViewHeader(title: "Entrada", subtitle: "Atribuições, menções e atualizações dos teus projetos.") {
                    Button("Atualizar", systemImage: "arrow.clockwise") { Task { await model.refreshInbox() } }
                        .buttonStyle(WSButtonStyle(variant: .quiet))
                        .disabled(model.isLoadingInbox)
                    Button("Marcar tudo como lido", systemImage: "checkmark") { model.markRead(model.inboxEntries.map(\.id)) }
                        .buttonStyle(WSButtonStyle())
                        .disabled(!model.inboxEntries.contains(where: \.isUnread))
                }
                SegmentedFilters(options: InboxFilter.allCases.map { ($0, $0.label) }, selection: $bindable.inboxFilter)
                ForEach(model.inboxErrors.sorted(by: { $0.key.rawValue < $1.key.rawValue }), id: \.key) { _, message in
                    InlineNotice(tone: .warning, title: "Atualização incompleta", detail: message) {}
                        .padding(.bottom, Size.space3)
                }
                if model.filteredInbox.isEmpty {
                    EmptyState(message: model.inboxEntries.isEmpty ? "Nenhuma notificação." : "Nenhuma notificação neste filtro.",
                               detail: model.activePorts((any InboxSourcePort).self).isEmpty
                                   ? "Conecte GitHub, Azure DevOps ou Microsoft Teams em Configurações para receber atribuições, revisões e menções."
                                   : nil,
                               symbol: "tray")
                } else {
                    GroupedList {
                        ForEach(model.filteredInbox) { entry in
                            ListRow(symbol: entry.item.kind.symbol, symbolTint: entry.isUnread ? Palette.accent : Palette.textSecondary,
                                    title: entry.item.title,
                                    detail: [model.displayName(entry.item.source), entry.item.detail,
                                             entry.item.date?.formatted(.relative(presentation: .named))].compactMap { $0 }.joined(separator: " · ")) {
                                if entry.isUnread {
                                    Circle().fill(Palette.accent).frame(width: 8, height: 8).accessibilityLabel("Não lida")
                                }
                            } action: {
                                model.markRead([entry.id])
                                if let url = entry.item.url { openURL(url) }
                            }
                        }
                    }
                }
            }
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .task { await model.refreshInbox() }
    }
}

extension InboxItem.Kind {
    var symbol: String {
        switch self {
        case .assignment: "person.crop.circle.badge.checkmark"
        case .mention: "at"
        case .reviewRequest: "eye"
        case .failure: "exclamationmark.triangle"
        case .update: "bell"
        }
    }
}
