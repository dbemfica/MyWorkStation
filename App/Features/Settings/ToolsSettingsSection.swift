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
        SettingsPage(title: "Ferramentas", subtitle: "Servidores MCP e skills de cada agente.", padding: padding) {
            Button("Atualizar", systemImage: "arrow.clockwise") { Task { await model.refreshTools() } }
                .buttonStyle(WSButtonStyle())
                .help("Ler de novo skills e servidores MCP das CLIs")
        } content: {
            if let error = model.tools.lastError {
                InlineNotice(tone: .error, title: error.message, detail: error.recovery) {
                    IconButton(symbol: "xmark", label: "Dispensar aviso", size: 28) { model.tools.clearError() }
                }
            }
            if agents.isEmpty { EmptyState(message: "Nenhum agente com servidores MCP ou skills.") }
            ForEach(agents.flatMap { model.accounts.accounts(of: $0.id) }.map(\.ref), id: \.self) { agentGroups($0) }
        }
        .task { await model.refreshTools() }
        .sheet(item: Binding(get: { creatingFor.map(AccountBox.init) }, set: { creatingFor = $0?.id })) { box in
            NewSkillSheet(account: box.id, agentName: model.agentLabel(box.id))
        }
        .confirmationDialog("Remover o skill \(skillToRemove?.skill.name ?? "")?",
                            isPresented: Binding(get: { skillToRemove != nil }, set: { if !$0 { skillToRemove = nil } }),
                            titleVisibility: .visible) {
            Button("Remover", role: .destructive) {
                guard let target = skillToRemove else { return }
                Task { await model.tools.remove(target.skill, account: target.account) }
                skillToRemove = nil
            }
            Button("Cancelar", role: .cancel) { skillToRemove = nil }
        } message: {
            Text("A pasta \(URL(fileURLWithPath: skillToRemove?.skill.path ?? "").deletingLastPathComponent().path) será apagada. As sessões abertas continuam com o skill até serem reiniciadas."
                + (skillToRemove.map { model.tools.isShared($0.skill) } == true ? " Outros agentes usam esta mesma pasta e também perdem o skill." : ""))
        }
    }

    private func agentGroups(_ account: AgentAccountRef) -> some View {
        let servers = model.tools.servers(of: account)
        let skills = model.tools.skills(of: account)
        let name = model.agentLabel(account)
        return VStack(alignment: .leading, spacing: Size.space3) {
            SectionTitle(text: name)
            SettingsGroup(title: "Servidores MCP",
                          note: "Para adicionar ou editar servidores MCP, use `\(model.tools.support(account)?.mcpCommand ?? "")` no terminal; depois reinicie a sessão do agente.") {
                if servers.isEmpty { SettingsNote(text: "Nenhum servidor MCP configurado.").settingsRowPadding() }
                ForEach(servers) { serverRow($0) }
            }
            HStack {
                Text("Skills").type(Typo.bodyEmphasis).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Novo skill", systemImage: "plus") { creatingFor = account }
                    .buttonStyle(WSButtonStyle())
                    .accessibilityHint("Cria um skill do \(name)")
            }
            SettingsGroup {
                if skills.isEmpty { SettingsNote(text: "Nenhum skill encontrado nas pastas do agente.").settingsRowPadding() }
                ForEach(skills) { skillRow($0, of: account) }
            }
        }
    }

    private func serverRow(_ server: MCPServerInfo) -> some View {
        VStack(alignment: .leading, spacing: Size.space1) {
            HStack(spacing: Size.space2) {
                Text(server.name).type(Typo.body).foregroundStyle(Palette.text)
                Pill(text: server.scope, symbol: "folder", tone: .neutral)
            }
            Text(server.transport).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.middle)
            if !server.secretKeys.isEmpty {
                SettingsNote(text: "Valores secretos não exibidos: \(server.secretKeys.joined(separator: ", "))")
            }
        }
        .settingsRowPadding()
        .accessibilityElement(children: .combine)
    }

    private func skillRow(_ skill: SkillInfo, of account: AgentAccountRef) -> some View {
        HStack(spacing: Size.space3) {
            VStack(alignment: .leading, spacing: Size.space1) {
                Text(skill.name).type(Typo.body).foregroundStyle(Palette.text)
                Text([skill.description, skill.source].filter { !$0.isEmpty }.joined(separator: " · "))
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(2)
            }
            Spacer(minLength: 0)
            Toggle("Mostrar nos menus", isOn: Binding(get: { !model.tools.hiddenSkills.contains(skill.name) },
                                                     set: { _ in model.tools.toggleHidden(skill.name) }))
                .clickableCursor()
                .toggleStyle(.switch)
                .labelsHidden()
                .help("Mostrar \(skill.name) nos menus $ e :")
                .accessibilityLabel("Mostrar \(skill.name) nos menus")
            IconButton(symbol: "trash", label: "Remover \(skill.name)", size: Size.controlMinHeight) { skillToRemove = (skill, account) }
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
    let agentName: String
    @State private var name = ""
    @State private var detail = ""
    @State private var instructions = ""
    @State private var confirming = false

    private var folder: String {
        let base = model.tools.support(account)?.skillsFolder ?? ""
        return (base.hasPrefix("/") ? "" : "~/") + base + "/" + (name.isEmpty ? "<nome>" : name)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text("Novo skill do \(agentName)").type(Typo.sectionTitle)
            TextField("Nome (ex.: revisar-pr)", text: $name).textFieldStyle(.roundedBorder)
            TextField("Descrição: quando o agente deve usar", text: $detail).textFieldStyle(.roundedBorder)
            Text("Instruções").type(Typo.label).foregroundStyle(Palette.textSecondary)
            TextEditor(text: $instructions).frame(minHeight: 140).font(.body)
                .accessibilityLabel("Instruções do skill")
            Text("Será criado em \(folder)/SKILL.md.").type(Typo.caption).foregroundStyle(Palette.textSecondary)
            HStack {
                Spacer()
                Button("Cancelar") { dismiss() }.buttonStyle(WSButtonStyle(variant: .secondary))
                Button("Criar skill") { confirming = true }
                    .buttonStyle(WSButtonStyle(variant: .primary))
                    .disabled(!SkillInfo.isValidName(name) || name.contains(":") || instructions.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(Size.space6)
        .frame(width: 480)
        .confirmationDialog("Gravar \(folder)/SKILL.md?", isPresented: $confirming, titleVisibility: .visible) {
            Button("Gravar") {
                Task {
                    if await model.tools.install(account: account, name: name, description: detail, body: instructions) { dismiss() }
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("O arquivo fica na pasta de skills do \(agentName) e vale para todas as sessões depois de reiniciadas.")
        }
    }
}
