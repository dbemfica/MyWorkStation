import Foundation

/// Identificador estável de uma conta dentro de um agente. Renomear a conta não o muda.
public struct AccountID: Hashable, Sendable, Codable, CustomStringConvertible {
    public let rawValue: String
    public init(_ rawValue: String = UUID().uuidString.lowercased()) { self.rawValue = rawValue }
    public var description: String { rawValue }

    /// O perfil padrão da CLI: o login que já existe no computador, usado sem variável de pasta.
    public static let main = AccountID("principal")
}

/// Uma conta de um agente: a chave de processos, estado, cota e consumo.
public struct AgentAccountRef: Hashable, Sendable, Codable {
    public let providerID: ConnectorID
    public let accountID: AccountID

    public init(_ providerID: ConnectorID, _ accountID: AccountID) {
        self.providerID = providerID
        self.accountID = accountID
    }

    public var isMain: Bool { accountID == .main }
}

/// Registro local de uma conta. Nome, identidade e pasta ficam só no estado do app: não aparecem ao descrever o valor.
public struct AgentAccount: Hashable, Sendable, Codable, Identifiable {
    public static let mainName = "Principal"
    /// Como o nome de fábrica aparece em inglês.
    static let mainNameInEnglish = "Main"

    public let id: AccountID
    public let providerID: ConnectorID
    public var name: String
    /// Identidade que o agente informou por último, para notar um login trocado fora do app.
    public var identity: String?
    /// Pasta do perfil; `nil` no perfil padrão da CLI. Não muda depois do login, porque a credencial se prende ao caminho.
    public let folder: String?
    /// Conectada pelo usuário; desconectar no app a deixa desligada também ao reabrir. Só vale nas contas com pasta.
    public var isEnabled = false
    /// O vínculo foi removido. O registro fica para o histórico de uso continuar com nome.
    public var isRemoved: Bool

    public init(id: AccountID, providerID: ConnectorID, name: String, identity: String? = nil, folder: String? = nil, isRemoved: Bool = false) {
        self.id = id
        self.providerID = providerID
        self.name = name
        self.identity = identity
        self.folder = folder
        self.isRemoved = isRemoved
    }

    public var ref: AgentAccountRef { AgentAccountRef(providerID, id) }

    /// Tira a identidade e a pasta de um texto que vai para a tela, um erro ou um diagnóstico.
    public func redacting(_ text: String) -> String {
        var clean = text
        if let folder, folder.count > 1 { clean = clean.replacingOccurrences(of: folder, with: "[pasta da conta]") }
        if let identity, !identity.isEmpty {
            clean = clean.replacingOccurrences(of: identity, with: "[conta]", options: .caseInsensitive)
        }
        return clean
    }
}

extension AgentAccount: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "AgentAccount(\(providerID)/\(id))" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["id": id.rawValue, "providerID": providerID.rawValue]) }
}

/// Contas cadastradas e a padrão de cada agente. O perfil padrão da CLI existe sempre, mesmo sem registro.
public struct AgentAccountBook: Hashable, Sendable, Codable {
    public enum Failure: Error, Hashable, Sendable {
        case emptyName, repeatedName, invalidFolder, folderInUse, unknownAccount

        public var message: AppText {
            switch self {
            case .emptyName: AppText("domain.giveTheAccountAName", "Dê um nome à conta.")
            case .repeatedName: AppText("domain.thisAgentAlreadyHasAnAccount", "Este agente já tem uma conta com esse nome.")
            case .invalidFolder: AppText("domain.enterTheFullFolderPath", "Informe o caminho completo da pasta.")
            case .folderInUse: AppText("domain.anotherAccountAlreadyUsesThatFolder", "Outra conta já usa essa pasta.")
            case .unknownAccount: AppText("domain.thatAccountNoLongerExists", "Essa conta não existe mais.")
            }
        }
    }

    private var records: [AgentAccount] = []
    private var defaults: [String: AccountID] = [:]

    public init() {}

    /// Contas vinculadas, com a principal primeiro.
    public func accounts(of provider: ConnectorID) -> [AgentAccount] {
        accountsWithHistory(of: provider).filter { !$0.isRemoved }
    }

    /// Também as removidas, para o histórico de uso.
    public func accountsWithHistory(of provider: ConnectorID) -> [AgentAccount] {
        [main(of: provider)] + records.filter { $0.providerID == provider && $0.id != .main }
    }

    public func hasSeveral(_ provider: ConnectorID) -> Bool { accounts(of: provider).count > 1 }

    /// O registro de uma conta, inclusive removida.
    public func account(_ ref: AgentAccountRef) -> AgentAccount? {
        accountsWithHistory(of: ref.providerID).first { $0.id == ref.accountID }
    }

    public func name(of ref: AgentAccountRef) -> String { account(ref)?.name ?? "Conta removida" }

    /// Nome para mostrar: só o de fábrica da conta principal é texto do app. Se outra conta, mesmo removida, já se chama
    /// como ele aparece em inglês, a principal ganha um complemento; o nome que a pessoa digitou não muda.
    public func nameText(of ref: AgentAccountRef) -> AppText {
        guard let account = account(ref) else { return AppText("account.removedName", "Conta removida") }
        guard ref.isMain, account.name == AgentAccount.mainName else { return .verbatim(account.name) }
        let english = ModelSearch.normalize(AgentAccount.mainNameInEnglish)
        let collides = accountsWithHistory(of: ref.providerID).contains { $0.id != .main && ModelSearch.normalize($0.name) == english }
        return collides ? AppText("account.mainNameDistinct", "Principal") : AppText("account.mainName", "Principal")
    }

    public func isRemoved(_ ref: AgentAccountRef) -> Bool { account(ref)?.isRemoved ?? true }

    public func defaultAccount(of provider: ConnectorID) -> AccountID {
        guard let id = defaults[provider.rawValue], !isRemoved(AgentAccountRef(provider, id)) else { return .main }
        return id
    }

    @discardableResult
    public mutating func add(to provider: ConnectorID, name: String, folder: String, id: AccountID = AccountID()) throws(Failure) -> AgentAccountRef {
        let name = try validName(name, for: provider, except: nil)
        guard folder.hasPrefix("/") else { throw .invalidFolder }
        let path = Self.standard(folder)
        guard path != "/" else { throw .invalidFolder }
        if let i = records.firstIndex(where: { $0.providerID == provider && $0.folder == path }) {
            guard records[i].isRemoved else { throw .folderInUse }
            records[i].isRemoved = false
            records[i].name = name
            return records[i].ref
        }
        let account = AgentAccount(id: id, providerID: provider, name: name, folder: path)
        records.append(account)
        return account.ref
    }

    public mutating func rename(_ ref: AgentAccountRef, to name: String) throws(Failure) {
        let name = try validName(name, for: ref.providerID, except: ref.accountID)
        guard account(ref) != nil else { throw .unknownAccount }
        update(ref) { $0.name = name }
    }

    public mutating func setIdentity(_ identity: String?, of ref: AgentAccountRef) {
        guard account(ref)?.identity != identity else { return }
        update(ref) { $0.identity = identity }
    }

    public mutating func setEnabled(_ on: Bool, for ref: AgentAccountRef) {
        guard !ref.isMain, account(ref)?.isEnabled != on else { return }
        update(ref) { $0.isEnabled = on }
    }

    public mutating func setDefault(_ ref: AgentAccountRef) {
        guard !isRemoved(ref) else { return }
        defaults[ref.providerID.rawValue] = ref.isMain ? nil : ref.accountID
    }

    /// Desfaz o vínculo local. A principal é o login da própria CLI e não sai da lista.
    public mutating func remove(_ ref: AgentAccountRef) {
        guard !ref.isMain else { return }
        update(ref) { $0.isRemoved = true }
        if defaults[ref.providerID.rawValue] == ref.accountID { defaults[ref.providerID.rawValue] = nil }
    }

    public mutating func restore(_ ref: AgentAccountRef) {
        update(ref) { $0.isRemoved = false }
    }

    private func main(of provider: ConnectorID) -> AgentAccount {
        records.first { $0.providerID == provider && $0.id == .main }
            ?? AgentAccount(id: .main, providerID: provider, name: AgentAccount.mainName)
    }

    private mutating func update(_ ref: AgentAccountRef, _ change: (inout AgentAccount) -> Void) {
        if let i = records.firstIndex(where: { $0.ref == ref }) {
            change(&records[i])
        } else if ref.isMain {
            var account = main(of: ref.providerID)
            change(&account)
            records.append(account)
        }
    }

    private func validName(_ text: String, for provider: ConnectorID, except id: AccountID?) throws(Failure) -> String {
        let name = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw .emptyName }
        let key = ModelSearch.normalize(name)
        guard !accounts(of: provider).contains(where: { $0.id != id && ModelSearch.normalize($0.name) == key }) else { throw .repeatedName }
        return name
    }

    /// Caminho sem `..` nem barra no fim, para comparar pastas.
    public static func standard(_ path: String) -> String {
        URL(fileURLWithPath: path, isDirectory: false).standardizedFileURL.path
    }
}

extension AgentAccountBook: CustomStringConvertible, CustomDebugStringConvertible, CustomReflectable {
    public var description: String { "AgentAccountBook(\(records.count) registros)" }
    public var debugDescription: String { description }
    public var customMirror: Mirror { Mirror(self, children: ["registros": records.count]) }
}
