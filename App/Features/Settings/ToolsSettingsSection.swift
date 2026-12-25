import SwiftUI
import Domain
import Application

/// Configurações → Ferramentas: servidores MCP e skills de cada agente.
/// Criar ou remover skill grava na pasta oficial da CLI e sempre pede confirmação.
struct ToolsSettingsSection: View {
    @Environment(AppModel.self) private var model
    let padding: CGFloat
    @State private var creatingFor: ConnectorID?
    @State private var skillToRemove: (skill: SkillInfo, provider: ConnectorID)?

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
            ForEach(agents, id: \.id) { agentGroups($0) }
        }
        .task { await model.refreshTools() }
        .sheet(item: Binding(get: { creatingFor.map(ProviderBox.init) }, set: { creatingFor = $0?.id })) { box in
            NewSkillSheet(provider: box.id, agentName: model.agentShortName(box.id))
        }
        .confirmationDialog("Remover o skill \(skillToRemove?.skill.name ?? "")?",
                            isPresented: Binding(get: { skillToRemove != nil }, set: { if !$0 { skillToRemove = nil } }),
                            titleVisibility: .visible) {
            Button("Remover", role: .destructive) {
                guard let target = skillToRemove else { return }
                Task { await model.tools.remove(target.skill, provider: target.provider) }
                skillToRemove = nil
            }
            Button("Cancelar", role: .cancel) { skillToRemove = nil }
        } message: {
            Text("A pasta \(URL(fileURLWithPath: skillToRemove?.skill.path ?? "").deletingLastPathComponent().path) será apagada. As sessões abertas continuam com o skill até serem reiniciadas."
                + (skillToRemove.map { model.tools.isShared($0.skill) } == true ? " Outros agentes usam esta mesma pasta e também perdem o skill." : ""))
        }
    }

    private func agentGroups(_ agent: ConnectorDescriptor) -> some View {
        let servers = model.tools.servers[agent.id] ?? []
        let skills = model.tools.skills[agent.id] ?? []
        let name = model.agentShortName(agent.id)
        return VStack(alignment: .leading, spacing: Size.space3) {
            SectionTitle(text: name)
            SettingsGroup(title: "Servidores MCP",
                          note: "Para adicionar ou editar servidores MCP, use `\(model.tools.support(agent.id)?.mcpCommand ?? "")` no terminal; depois reinicie a sessão do agente.") {
                if servers.isEmpty { SettingsNote(text: "Nenhum servidor MCP configurado.").settingsRowPadding() }
                ForEach(servers) { serverRow($0) }
            }
            HStack {
                Text("Skills").type(Typo.bodyEmphasis).foregroundStyle(Palette.text).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Novo skill", systemImage: "plus") { creatingFor = agent.id }
                    .buttonStyle(WSButtonStyle())
                    .accessibilityHint("Cria um skill do \(name)")
            }
            SettingsGroup {
                if skills.isEmpty { SettingsNote(text: "Nenhum skill encontrado nas pastas do agente.").settingsRowPadding() }
                ForEach(skills) { skillRow($0, of: agent.id) }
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

    private func skillRow(_ skill: SkillInfo, of provider: ConnectorID) -> some View {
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
            IconButton(symbol: "trash", label: "Remover \(skill.name)", size: Size.controlMinHeight) { skillToRemove = (skill, provider) }
        }
        .settingsRowPadding()
    }
}

private struct ProviderBox: Identifiable {
    let id: ConnectorID
}

/// Criação de skill: o arquivo só é gravado depois da confirmação.
struct NewSkillSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let provider: ConnectorID
    let agentName: String
    @State private var name = ""
    @State private var detail = ""
    @State private var instructions = ""
    @State private var confirming = false

    private var folder: String {
        "~/\(model.tools.support(provider)?.skillsFolder ?? "")/" + (name.isEmpty ? "<nome>" : name)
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
                    if await model.tools.install(provider: provider, name: name, description: detail, body: instructions) { dismiss() }
                }
            }
            Button("Cancelar", role: .cancel) {}
        } message: {
            Text("O arquivo fica na pasta de skills do \(agentName) e vale para todas as sessões depois de reiniciadas.")
        }
    }
}
