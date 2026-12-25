import SwiftUI
import Domain
import Application
import Adapters

/// Teams: lista de conversas + conversa com resposta, seguindo o protótipo (split).
struct TeamsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.openURL) private var openURL
    let connector: ConnectorID
    @State private var conversations: [Conversation] = []
    @State private var selected: String?
    @State private var messages: [TeamsMessage] = []
    @State private var thread: TeamsMessage?
    @State private var replies: [TeamsMessage] = []
    @State private var listError: String?
    @State private var messageError: String?
    @State private var loading = false

    private var port: (any MessagingPort)? { model.composition.port(connector, (any MessagingPort).self) }
    private var account: String? { model.account(connector) }
    private var isOffline: Bool { if case .offline = model.connectors.states[connector] { true } else { false } }
    private var current: Conversation? { conversations.first { $0.id == selected } }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ViewHeader(title: "Teams", subtitle: ["Menções e conversas", account].compactMap { $0 }.joined(separator: " · ")) {
                Button("Atualizar", systemImage: "arrow.clockwise") { Task { await loadConversations(); await loadMessages() } }
                    .buttonStyle(WSButtonStyle(variant: .quiet)).disabled(loading)
            }
            if isOffline {
                InlineNotice(tone: .warning, title: "Offline", detail: "Mostrando o último resultado. Envio desabilitado até reconectar.") {}
                    .padding(.bottom, Size.space3)
            }
            if let listError {
                InlineNotice(tone: .warning, title: "Não foi possível atualizar", detail: listError) {
                    Button("Tentar novamente") { Task { await loadConversations() } }.buttonStyle(WSButtonStyle(variant: .link))
                }
                .padding(.bottom, Size.space3)
            }
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    conversationList.frame(minWidth: 200, idealWidth: 260, maxWidth: 300)
                    panel.frame(minWidth: 380, maxWidth: .infinity)
                }
                VStack(alignment: .leading, spacing: 12) { conversationList; panel }
            }
        }
        .task(id: model.workRefreshToken) {
            if conversations.isEmpty { await loadConversations() }
            await loadMessages()
        }
        .onChange(of: selected) { thread = nil; replies = []; Task { await loadMessages() } }
        .onChange(of: thread) { Task { await loadReplies() } }
    }

    // MARK: Lista

    @ViewBuilder private var conversationList: some View {
        if conversations.isEmpty {
            if loading { HStack { ProgressView().controlSize(.small); Text("Carregando…").type(Typo.metadata) } }
            else { EmptyState(message: "Nenhuma conversa encontrada.", symbol: "person.2") }
        } else {
            VStack(alignment: .leading, spacing: Size.space3) {
                let chats = conversations.filter { $0.kind == .chat }
                let channels = conversations.filter { $0.kind == .channel }
                if !chats.isEmpty { group("Chats", chats) }
                if !channels.isEmpty { group("Canais", channels) }
            }
        }
    }

    private func group(_ title: String, _ list: [Conversation]) -> some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            SectionTitle(text: title)
            GroupedList {
                ForEach(list) { c in
                    ListRow(symbol: c.kind == .chat ? "bubble.left.and.bubble.right" : "number", title: c.title,
                            detail: c.detail, isCurrent: c.id == selected, showsChevron: false) {
                        if model.unreadMention(in: c.id) { Circle().fill(Palette.success).frame(width: 8, height: 8).accessibilityLabel("Menção não lida") }
                    } action: { selected = c.id }
                }
            }
        }
    }

    // MARK: Conversa

    @ViewBuilder private var panel: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            if let c = current {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(c.title).type(Typo.sectionTitle).foregroundStyle(Palette.text)
                        if let d = c.kind == .channel ? c.detail.map({ "Canal de \($0)" }) : c.detail {
                            Text(d).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                        }
                    }
                    Spacer()
                    if let url = c.url { Button("Abrir no Teams") { openURL(url) }.buttonStyle(WSButtonStyle(variant: .link)) }
                }
                if let messageError {
                    InlineNotice(tone: .warning, title: "Não foi possível carregar as mensagens", detail: messageError) {
                        Button("Tentar novamente") { Task { await loadMessages() } }.buttonStyle(WSButtonStyle(variant: .link))
                    }
                }
                if messages.isEmpty && messageError == nil {
                    Text(loading ? "Carregando…" : "Sem mensagens recentes.").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                }
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(messages) { m in
                        messageRow(m, in: c)
                        if thread?.id == m.id {
                            ForEach(replies) { r in messageRow(r, in: c).padding(.leading, Size.space6) }
                        }
                    }
                }
                ReplyBox(connector: connector, conversation: c, replyTo: thread, disabled: isOffline) { thread = nil }
            } else {
                EmptyState(message: "Escolha uma conversa.", symbol: "bubble.left.and.bubble.right")
            }
        }
        .padding(15)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusSurface).stroke(Palette.border, lineWidth: Size.borderWidth))
    }

    private func messageRow(_ m: TeamsMessage, in c: Conversation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(m.author).type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                if let d = m.date { Text(d.formatted(date: .abbreviated, time: .shortened)).type(Typo.caption).foregroundStyle(Palette.textSecondary) }
                if m.mentionsMe { Pill(text: "Menção", symbol: "at", tone: .good) }
                Spacer()
                if c.kind == .channel && m.replyToID == nil {
                    Button(thread?.id == m.id ? "Fechar thread" : "Responder") { thread = thread?.id == m.id ? nil : m }
                        .buttonStyle(WSButtonStyle(variant: .link))
                        .accessibilityLabel(thread?.id == m.id ? "Fechar thread de \(m.author)" : "Responder na thread de \(m.author)")
                }
            }
            Text(m.text).type(Typo.body).foregroundStyle(Palette.text).textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 9)
        .frame(maxWidth: .infinity, alignment: .leading)
        .overlay(alignment: .bottom) { Rectangle().fill(Palette.separator).frame(height: 1) }
        .accessibilityElement(children: .combine)
    }

    // MARK: Carregamento

    private func loadConversations() async {
        guard let port else { return }
        loading = true
        defer { loading = false }
        do {
            conversations = try await port.listConversations()
            if selected == nil || !conversations.contains(where: { $0.id == selected }) { selected = conversations.first?.id }
            listError = nil
        } catch { listError = WorkErrorText.describe(error) }
    }

    private func loadMessages() async {
        guard let port, let c = current else { return }
        do {
            messages = try await port.messages(in: c)
            messageError = nil
            model.markMentionsRead(in: c.id)
            await loadReplies()
        } catch { messageError = WorkErrorText.describe(error) }
    }

    private func loadReplies() async {
        guard let port, let c = current, let thread else { replies = []; return }
        replies = (try? await port.replies(to: thread, in: c)) ?? []
    }
}

/// Campo de resposta com rascunho preservado por conversa/thread e confirmação antes de enviar.
struct ReplyBox: View {
    @Environment(AppModel.self) private var model
    let connector: ConnectorID
    let conversation: Conversation
    let replyTo: TeamsMessage?
    let disabled: Bool
    let onSent: () -> Void

    private var key: String { AppModel.messageDraftKey(conversation, replyTo: replyTo) }
    private var label: String { replyTo.map { "Sua resposta na thread de \($0.author)" } ?? "Sua resposta" }

    var body: some View {
        @Bindable var model = model
        VStack(alignment: .leading, spacing: 6) {
            Text(label).type(Typo.label).foregroundStyle(Palette.textSecondary)
            TextEditor(text: Binding(get: { model.messageDrafts[key] ?? "" }, set: { model.messageDrafts[key] = $0 }))
                .font(.system(size: 14)).frame(minHeight: 84, maxHeight: 160)
                .scrollContentBackground(.hidden).padding(6)
                .background(RoundedRectangle(cornerRadius: Size.radiusControl).fill(Palette.rail))
                .overlay(RoundedRectangle(cornerRadius: Size.radiusControl).stroke(Palette.border, lineWidth: Size.borderWidth))
                .accessibilityLabel(label)
                .accessibilityIdentifier("teams-reply")
            HStack {
                Spacer()
                Button(replyTo == nil ? "Enviar resposta" : "Responder na thread", systemImage: "paperplane") { send() }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(disabled || (model.messageDrafts[key] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(.top, Size.space2)
    }

    private func send() {
        if model.requestMessage(in: conversation, replyTo: replyTo, on: connector) { onSent() }
    }
}
