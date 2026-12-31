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
                Text(UIText(.settingsAccounts)).type(Typo.label).foregroundStyle(Palette.textSecondary).accessibilityAddTraits(.isHeader)
                Spacer(minLength: Size.space2)
                AddAccountButton(descriptor: descriptor)
            }
            GroupedList { ForEach(accounts) { row($0) } }
        }
        .alert(UIText(.settingsRenameAccount), isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField(UIText(.settingsAccountName), text: $newName)
            Button(UIText(.commonCancel), role: .cancel) {}
            Button(UIText(.settingsRename)) { if let renaming { model.renameAccount(renaming, to: newName) } }
        }
        .confirmationDialog(UIText { [name = removing.map { model.accounts.nameText(of: $0) }] text in .settingsRemoveAccountQuestion(name: name.map { text(UIText($0)) } ?? "") },
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), titleVisibility: .visible) {
            Button(UIText(.settingsRemove), role: .destructive) {
                if let ref = removing { Task { await model.removeAccount(ref) } }
                removing = nil
            }
            Button(UIText(.commonCancel), role: .cancel) { removing = nil }
        } message: { Text(removing.map(removalNote) ?? .verbatim("")) }
    }

    private func removalNote(_ ref: AgentAccountRef) -> UIText {
        let count = model.conversations(using: ref)
        return count == 0 ? UIText(.settingsRemoveAccountNoteUnused) : UIText(.settingsRemoveAccountNoteUsed(count: count))
    }

    private func actionTitle(_ action: ConnectorAction) -> UIText { action == .reconnect ? UIText(.settingsSignInAgain) : action.label }

    private func row(_ account: AgentAccount) -> some View {
        let ref = account.ref
        let state = model.accounts.state(ref)
        let isDefault = model.accounts.defaultAccount(of: descriptor.id) == account.id
        return VStack(alignment: .leading, spacing: Size.space2) {
            HStack(spacing: Size.space2) {
                Text(model.accounts.nameText(of: account.ref)).type(Typo.bodyEmphasis).foregroundStyle(Palette.text)
                if isDefault { Pill(text: UIText(.commonDefault), symbol: "checkmark", tone: .neutral) }
                Spacer(minLength: Size.space2)
                if model.accounts.isBusy(ref) { ProgressView().controlSize(.small).accessibilityLabel(UIText(.settingsChecking)) }
                HStack(spacing: Size.space1) {
                    StatusGlyph(symbol: state.symbol, tone: state.tone)
                    Text(state.label).type(Typo.metadata).foregroundStyle(state.tone.foreground)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(UIText { [name = model.accounts.nameText(of: account.ref), label = state.label] text in .settingsAccountState(name: text(UIText(name)), state: text(label)) })
            }
            if let details = state.details {
                ConnectionDetailsGrid(details: details)
            } else {
                Text(ref.isMain ? UIText(.settingsDefaultCliProfile) : UIText(.settingsOwnFolder)).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
            }
            if case .identityChanged = model.accounts.block(ref) {
                IdentityChangeNotice(ref: ref)
            } else if state.showsGuidanceInRow, let text = state.guidance {
                Text(text).type(Typo.metadata).foregroundStyle(state.tone == .error ? Palette.error : Palette.textSecondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            FlowLayout(spacing: Size.space2) {
                ForEach(state.availableActions, id: \.self) { action in
                    Button(actionTitle(action)) { Task { await model.runAccount(action, on: ref) } }
                        .buttonStyle(WSButtonStyle())
                        .disabled(model.accounts.isBusy(ref))
                        .accessibilityLabel(UIText { [title = actionTitle(action), name = model.accounts.nameText(of: account.ref)] text in
                            .settingsActionOnAccount(action: text(title), name: text(UIText(name)))
                        })
                }
                if !isDefault {
                    Button(UIText(.settingsSetAsDefault)) { model.accounts.setDefault(ref) }.buttonStyle(WSButtonStyle(variant: .quiet))
                        .accessibilityLabel(UIText { [name = model.accounts.nameText(of: account.ref)] text in .settingsSetAccountAsDefault(name: text(UIText(name))) })
                }
                Button(UIText(.settingsRename19)) {
                    newName = account.name
                    renaming = ref
                }
                .buttonStyle(WSButtonStyle(variant: .quiet)).accessibilityLabel(UIText { [name = model.accounts.nameText(of: account.ref)] text in .settingsRenameNamed(name: text(UIText(name))) })
                if !ref.isMain {
                    Button(UIText(.settingsRemove21)) { removing = ref }.buttonStyle(WSButtonStyle(variant: .quiet)).accessibilityLabel(UIText { [name = model.accounts.nameText(of: account.ref)] text in .settingsRemoveNamed(name: text(UIText(name))) })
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
            InlineNotice(tone: .warning, title: UIText(.settingsThisAccountsSignInChanged), detail: UIText(.settingsItWasFromAndIsNow(from: from, to: to))) {
                Button(UIText(.settingsUseTheNewSignIn)) { model.accounts.confirmIdentity(ref) }.buttonStyle(WSButtonStyle())
            }
        }
    }
}

/// Abre o cadastro de mais uma conta do agente.
struct AddAccountButton: View {
    let descriptor: ConnectorDescriptor
    @State private var adding = false

    var body: some View {
        Button(UIText(.settingsAddAccount), systemImage: "plus") { adding = true }
            .buttonStyle(WSButtonStyle())
            .accessibilityLabel(UIText(.settingsAddAccountToDisplayName(displayName: descriptor.displayName)))
            .interfaceSheet(isPresented: $adding) { AddAccountSheet(descriptor: descriptor) }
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
    @State private var error: UIText?
    @State private var isAdding = false

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space4) {
            Text(UIText(.settingsNewDisplayNameAccount(displayName: descriptor.displayName))).type(Typo.sectionTitle)
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(UIText(.settingsName)).type(Typo.label).foregroundStyle(Palette.textSecondary)
                TextField(UIText(.settingsEGCompany), text: $name).textFieldStyle(.roundedBorder).accessibilityLabel(UIText(.settingsAccountName))
                    .onSubmit(add)
            }
            VStack(alignment: .leading, spacing: Size.space2) {
                note("person.badge.key", UIText(.settingsSignInOpensInDisplayNameS(displayName: descriptor.displayName)))
                note("folder", UIText(.settingsTheAccountUsesItsOwnFolder))
                if let extra = model.accounts.accountNotice(descriptor.id) { note("info.circle", UIText(extra)) }
            }
            DisclosureGroup(UIText(.settingsAdvanced), isExpanded: $showsAdvanced) {
                VStack(alignment: .leading, spacing: Size.space1) {
                    TextField(UIText(.settingsExistingFolderOptional), text: $folder).textFieldStyle(.roundedBorder).accessibilityLabel(UIText(.settingsExistingFolder))
                    SettingsNote(text: UIText(.settingsUseAProfileFolderThatAlready))
                }
                .padding(.top, Size.space2)
            }
            .clickableCursor()
            if let error { Text(error).type(Typo.metadata).foregroundStyle(Palette.error) }
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle(variant: .secondary))
                Button(UIText(.settingsAddAndSignIn), action: add)
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(isAdding || name.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
        .padding(Size.space6)
        .frame(width: 480)
        .background(Palette.canvas)
    }

    private func note(_ symbol: String, _ text: UIText) -> some View {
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
