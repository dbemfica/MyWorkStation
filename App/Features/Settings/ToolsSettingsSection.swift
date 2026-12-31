import SwiftUI
import Domain
import Application

/// Configurações → Ferramentas: servidores MCP e skills de cada agente.
/// Criar ou remover skill grava na pasta oficial da CLI e sempre pede confirmação.
struct ToolsSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    @State private var creatingFor: AgentAccountRef?
    @State private var skillToRemove: (skill: SkillInfo, account: AgentAccountRef)?

    private var agents: [ConnectorDescriptor] {
        model.agentDescriptors.filter { model.tools.support($0.id) != nil }
    }

    var body: some View {
        SettingsPage(title: UIText(.settingsTools), subtitle: UIText(.settingsMcpServersAndSkillsOfEach), padding: padding) {
            Button(UIText(.settingsRefresh), systemImage: "arrow.clockwise") { Task { await model.refreshTools() } }
                .buttonStyle(WSButtonStyle())
                .help(UIText(.settingsReadSkillsAndMcpServersFrom))
        } content: {
            if let error = model.tools.lastError {
                InlineNotice(tone: .error, title: UIText(error.shownMessage), detail: error.shownRecovery.map { UIText($0) }) {
                    IconButton(symbol: "xmark", label: UIText(.settingsDismissNotice), size: 28) { model.tools.clearError() }
                }
            }
            if agents.isEmpty { EmptyState(message: UIText(.settingsNoAgentsWithMcpServersOr)) }
            ForEach(agents.flatMap { model.accounts.accounts(of: $0.id) }.map(\.ref), id: \.self) { agentGroups($0) }
        }
        .task { await model.refreshTools() }
        .interfaceSheet(item: Binding(get: { creatingFor.map(AccountBox.init) }, set: { creatingFor = $0?.id })) { box in
            NewSkillSheet(account: box.id, agentName: model.agentLabel(box.id))
        }
        .confirmationDialog(UIText(.settingsRemoveTheNameSkill(name: skillToRemove?.skill.name ?? "")),
                            isPresented: Binding(get: { skillToRemove != nil }, set: { if !$0 { skillToRemove = nil } }),
                            titleVisibility: .visible) {
            Button(UIText(.settingsRemove), role: .destructive) {
                guard let target = skillToRemove else { return }
                Task { await model.tools.remove(target.skill, account: target.account) }
                skillToRemove = nil
            }
            Button(UIText(.commonCancel), role: .cancel) { skillToRemove = nil }
        } message: {
            let path = URL(fileURLWithPath: skillToRemove?.skill.path ?? "").deletingLastPathComponent().path
            let isShared = skillToRemove.map { model.tools.isShared($0.skill) } == true
            Text(isShared ? UIText(.settingsRemoveSharedSkillMessage(path: path)) : UIText(.settingsRemoveSkillMessage(path: path)))
        }
    }

    private func agentGroups(_ account: AgentAccountRef) -> some View {
        let servers = model.tools.servers(of: account)
        let skills = model.tools.skills(of: account)
        let name = model.agentLabel(account)
        return VStack(alignment: .leading, spacing: Size.space3) {
            SectionTitle(text: name)
            SettingsGroup(title: UIText(.settingsMcpServers),
                          note: UIText(.settingsToAddOrEditMcpServers(mcpCommand: model.tools.support(account)?.mcpCommand ?? ""))) {
                if servers.isEmpty { SettingsNote(text: UIText(.settingsNoMcpServersConfigured)).settingsRowPadding() }
                ForEach(servers) { serverRow($0) }
            }
            HStack {
                Text(UIText(.settingsSkills)).type(Typo.bodyEmphasis).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Button(UIText(.settingsNewSkill), systemImage: "plus") { creatingFor = account }
                    .buttonStyle(WSButtonStyle())
                    .accessibilityHint(UIText { [name] text in .settingsCreatesASkillFor(name: text(name)) })
            }
            SettingsGroup {
                if skills.isEmpty { SettingsNote(text: UIText(.settingsNoSkillsFoundInTheAgents)).settingsRowPadding() }
                ForEach(skills) { skillRow($0, of: account) }
            }
        }
    }

    private func serverRow(_ server: MCPServerInfo) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            HStack(spacing: Size.space2) {
                Text(server.name).type(Typo.body).foregroundStyle(Palette.text)
                Pill(text: KnownName.scope(server.scope), symbol: "folder", tone: .neutral)
            }
            Text(server.transport).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
            if !server.secretKeys.isEmpty {
                SettingsNote(text: UIText(.settingsSecretValuesNotShownJoined(joined: server.secretKeys.joined(separator: ", "))))
            }
        }
        .settingsRowPadding()
        .accessibilityElement(children: .combine)
    }

    private func skillRow(_ skill: SkillInfo, of account: AgentAccountRef) -> some View {
        HStack(spacing: Size.space3) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(skill.name).type(Typo.body).foregroundStyle(Palette.text)
                Text(UIText.joined([skill.description.isEmpty ? nil : .verbatim(skill.description), skill.source.isEmpty ? nil : skill.sourceText]))
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            Toggle(UIText(.settingsShowInMenus), isOn: Binding(get: { !model.tools.hiddenSkills.contains(skill.name) },
                                                     set: { _ in model.tools.toggleHidden(skill.name) }))
                .clickableCursor()
                .toggleStyle(.switch)
                .labelsHidden()
                .help(UIText(.settingsShowNameInTheAndMenus(name: skill.name)))
                .accessibilityLabel(UIText(.settingsShowNameInTheMenus(name: skill.name)))
            IconButton(symbol: "trash", label: UIText(.settingsRemoveName(name: skill.name)), size: Size.controlMinHeight) { skillToRemove = (skill, account) }
        }
        .settingsRowPadding()
    }
}

private struct AccountBox: Identifiable {
    let id: AgentAccountRef
}

/// Criação de skill: o arquivo só é gravado depois da confirmação.
struct NewSkillSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let account: AgentAccountRef
    let agentName: UIText
    @State private var name = ""
    @State private var detail = ""
    @State private var instructions = ""
    @State private var confirming = false

    @Environment(\.locale) private var locale

    private var folder: String {
        let base = model.tools.support(account)?.skillsFolder ?? ""
        return (base.hasPrefix("/") ? "" : "~/") + base + "/" + (name.isEmpty ? UIText(.settingsSkillNamePlaceholder).resolved(in: locale) : name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text(UIText { [agentName] text in .settingsNewSkillFor(name: text(agentName)) }).type(Typo.sectionTitle)
            TextField(UIText(.settingsNameEGReviewPr), text: $name).textFieldStyle(.roundedBorder)
            TextField(UIText(.settingsDescriptionWhenTheAgentShouldUse), text: $detail).textFieldStyle(.roundedBorder)
            Text(UIText(.settingsInstructions)).type(Typo.label).foregroundStyle(Palette.textSecondary)
            TextEditor(text: $instructions).frame(minHeight: 140).font(.body)
                .accessibilityLabel(UIText(.settingsSkillInstructions))
            Text(UIText(.settingsItWillBeCreatedAtFolder(folder: folder))).type(Typo.caption).foregroundStyle(Palette.textSecondary)
            HStack {
                Spacer()
                Button(UIText(.commonCancel)) { dismiss() }.buttonStyle(WSButtonStyle(variant: .secondary))
                Button(UIText(.settingsCreateSkill)) { confirming = true }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(!SkillInfo.isValidName(name) || name.contains(":") || instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Size.space6)
        .frame(width: 480)
        .confirmationDialog(UIText(.settingsSaveFolderSkillMd(folder: folder)), isPresented: $confirming, titleVisibility: .visible) {
            Button(UIText(.settingsSave)) {
                Task {
                    if await model.tools.install(account: account, name: name, description: detail, body: instructions) { dismiss() }
                }
            }
            Button(UIText(.commonCancel), role: .cancel) {}
        } message: {
            Text(UIText { [agentName] text in .settingsSkillFileNote(name: text(agentName)) })
        }
    }
}
