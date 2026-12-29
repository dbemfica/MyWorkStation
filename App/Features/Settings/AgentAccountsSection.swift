import SwiftUI
import Domain
import Application

/// Contas de um agente com mais de uma, em Configurações → Conectores: estado, dados e ações de cada uma.
struct AgentAccountsSection: View {
    @Environment(AppModel.self) private var model
    let descriptor: ConnectorDescriptor
    @State private var renaming: AgentAccountRef?
    @State private var newName = ""
    @State private var removing: AgentAccountRef?

    private var accounts: [AgentAccount] { model.accounts.accounts(of: descriptor.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            HStack {
                Text("Contas").type(Typo.label).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Size.space2)
                AddAccountButton(descriptor: descriptor)
            }
            GroupedList { ForEach(accounts) { row($0) } }
        }
        .alert("Renomear conta", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Nome da conta", text: $newName)
            Button("Cancelar", role: .cancel) {}
            Button("Renomear") { if let renaming { model.renameAccount(renaming, to: newName) } }
        }
        .confirmationDialog("Remover a conta “\(removing.map(model.accounts.name) ?? "")”?",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button("Remover", role: .destructive) {
                if let ref = removing { Task { await model.removeAccount(ref) } }
                removing = nil
            }
            Button("Cancelar", role: .cancel) { removing = nil }
        } message: { Text(removing.map(removalNote) ?? "") }
    }

    private func removalNote(_ ref: AgentAccountRef) -> String {
        let count = model.conversations(using: ref)
        let used = count == 0 ? "" : count == 1 ? " Uma conversa usa esta conta e deixa de enviar mensagens."
            : " \(count) conversas usam esta conta e deixam de enviar mensagens."
        return "Só o vínculo com o app é desfeito: o login na CLI continua ativo e a pasta da conta não é apagada.\(used) O histórico de uso continua com o nome dela."
    }

    private func row(_ account: AgentAccount) -> some View {
        let ref = account.ref
        let state = model.accounts.state(ref)
        let isDefault = model.accounts.defaultAccount(of: descriptor.id) == account.id
        return VStack(alignment: .leading, spacing: Size.space2) {
            HStack(spacing: Size.space2) {
                Text(account.name).type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                if isDefault { Pill(text: "Padrão", symbol: "checkmark", tone: .neutral) }
                Spacer(minLength: Size.space2)
                if model.accounts.isBusy(ref) { ProgressView().controlSize(.small).accessibilityLabel("Verificando") }
                HStack(spacing: Size.space1) {
                    StatusGlyph(symbol: state.symbol, tone: state.tone)
                    Text(state.label).type(Typo.metadata).foregroundStyle(state.tone.foreground)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Estado de \(account.name): \(state.label)")
            }
            if let details = state.details {
                ConnectionDetailsGrid(details: details)
            } else {
                Text(ref.isMain ? "Perfil padrão da CLI" : "Pasta própria").type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            }
            if case .identityChanged = model.accounts.block(ref) {
                IdentityChangeNotice(ref: ref)
            } else if state.showsGuidanceInRow, let text = state.guidance {
                Text(text).type(Typo.metadata).foregroundStyle(state.tone == .error ? Palette.error : Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FlowLayout(spacing: Size.space2) {
                ForEach(state.availableActions, id: \.self) { action in
                    Button(action == .reconnect ? "Reautenticar" : action.label) { Task { await model.runAccount(action, on: ref) } }
                        .buttonStyle(WSButtonStyle())
                        .disabled(model.accounts.isBusy(ref))
                        .accessibilityLabel("\(action == .reconnect ? "Reautenticar" : action.label) \(account.name)")
                }
                if !isDefault {
                    Button("Definir como padrão") { model.accounts.setDefault(ref) }.buttonStyle(WSButtonStyle(variant: .quiet))
                        .accessibilityLabel("Definir \(account.name) como padrão")
                }
                Button("Renomear…") {
                    newName = account.name
                    renaming = ref
                }
                .buttonStyle(WSButtonStyle(variant: .quiet)).accessibilityLabel("Renomear \(account.name)")
                if !ref.isMain {
                    Button("Remover…") { removing = ref }.buttonStyle(WSButtonStyle(variant: .quiet)).accessibilityLabel("Remover \(account.name)")
                }
            }
        }
        .padding(Size.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("account-row-\(account.name)")
    }
}

/// Confirmação do login trocado fora do app: na linha do agente com uma conta só, ou na da conta quando há várias.
struct IdentityChangeNotice: View {
    @Environment(AppModel.self) private var model
    let ref: AgentAccountRef

    var body: some View {
        if case .identityChanged(let from, let to) = model.accounts.block(ref) {
            InlineNotice(tone: .warning, title: "O login desta conta mudou", detail: "Era \(from) e agora é \(to). As conversas esperam a sua confirmação.") {
                Button("Usar o login novo") { model.accounts.confirmIdentity(ref) }.buttonStyle(WSButtonStyle())
            }
        }
    }
}

/// Abre o cadastro de mais uma conta do agente.
struct AddAccountButton: View {
    let descriptor: ConnectorDescriptor
    @State private var adding = false

    var body: some View {
        Button("Adicionar conta", systemImage: "plus") { adding = true }
            .buttonStyle(WSButtonStyle())
            .accessibilityLabel("Adicionar conta ao \(descriptor.displayName)")
            .sheet(isPresented: $adding) { AddAccountSheet(descriptor: descriptor) }
    }
}

/// Nome da conta nova e o que muda com ela. O login segue pelo fluxo oficial da CLI.
struct AddAccountSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let descriptor: ConnectorDescriptor
    @State private var name = ""
    @State private var folder = ""
    @State private var showsAdvanced = false
    @State private var error: String?
    @State private var isAdding = false

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text("Nova conta do \(descriptor.displayName)").type(Typo.sectionTitle)
            VStack(alignment: .leading, spacing: Size.space1) {
                Text("Nome").type(Typo.label).foregroundStyle(Palette.textSecondary)
                TextField("Ex.: Empresa", text: $name).textFieldStyle(.roundedBorder).accessibilityLabel("Nome da conta")
                    .onSubmit(add)
            }
            VStack(alignment: .leading, spacing: Size.space2) {
                note("person.badge.key", "O login abre no fluxo oficial do \(descriptor.displayName). O app não lê nem guarda a credencial.")
                note("folder", "A conta usa uma pasta própria e começa sem os skills, servidores MCP, ajustes e histórico da outra.")
                if let extra = model.accounts.accountNotice(descriptor.id) { note("info.circle", extra) }
            }
            DisclosureGroup("Avançado", isExpanded: $showsAdvanced) {
                VStack(alignment: .leading, spacing: Size.space1) {
                    TextField("Pasta existente (opcional)", text: $folder).textFieldStyle(.roundedBorder).accessibilityLabel("Pasta existente")
                    SettingsNote(text: "Use uma pasta de perfil que já existe. Deixe vazio para o app criar uma.")
                }
                .padding(.top, Size.space2)
            }
            .clickableCursor()
            if let error { Text(error).type(Typo.metadata).foregroundStyle(Palette.error) }
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle(variant: .secondary))
                Button("Adicionar e entrar", action: add)
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(isAdding || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Size.space6)
        .frame(width: 480)
        .background(Palette.canvas)
    }

    private func note(_ symbol: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Size.space2) {
            Image(systemName: symbol).frame(width: Size.iconSmall).foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
            Text(text).type(Typo.metadata).foregroundStyle(Palette.textSecondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func add() {
        guard !isAdding else { return }
        isAdding = true
        Task {
            let existing = folder.trimmingCharacters(in: .whitespacesAndNewlines)
            error = await model.addAccount(to: descriptor.id, name: name, existingFolder: existing.isEmpty ? nil : existing)
            isAdding = false
            if error == nil { dismiss() }
        }
    }
}
