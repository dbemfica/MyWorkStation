import Foundation
import Observation
import Domain

/// Conector de uma conta: os próprios processos, estado e caches.
public typealias AgentAccountConnector = WorkstationConnector & AgentRuntimePort

/// Porta do agente que aceita várias contas (`runtimeCapabilities.multipleAccounts`). O registro continua com um conector
/// por agente, e ele cria um conector separado para cada conta adicional.
public protocol AgentAccountsPort: Sendable {
    /// Conector preso à pasta da conta. O perfil padrão não passa por aqui: roda sem variável de pasta.
    func makeAccount(folder: String) -> any AgentAccountConnector
    /// Ajustes iniciais de uma pasta que o app acabou de criar. Nunca recebe uma pasta existente do usuário.
    func prepareAccountFolder(_ folder: String) throws
    /// Pasta do perfil padrão da CLI, recusada como conta nova.
    var defaultAccountFolder: String? { get }
    /// O que uma conta deste agente tem de diferente, para a tela avisar.
    var accountNotice: AppText? { get }
}

extension AgentAccountsPort {
    public func prepareAccountFolder(_ folder: String) throws {}
    public var accountNotice: AppText? { nil }
}

/// Operações de disco do cadastro de contas (simuladas nos testes).
public struct AccountFolders: Sendable {
    public var create: @Sendable (String) throws -> Void
    public var exists: @Sendable (String) -> Bool

    public init(create: @escaping @Sendable (String) throws -> Void, exists: @escaping @Sendable (String) -> Bool) {
        self.create = create
        self.exists = exists
    }

    /// Pastas acessíveis só ao usuário.
    public static let local = AccountFolders(create: { path in
        try FileManager.default.createDirectory(atPath: path, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
    }, exists: { path in
        var isFolder: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isFolder) && isFolder.boolValue
    })
}

/// Por que uma conta não pode receber turnos.
public enum AgentAccountBlock: Hashable, Sendable {
    /// O vínculo foi removido em Configurações.
    case removed
    /// Desconectada, sem login ou com a sessão expirada.
    case needsConnection
    /// O login da pasta mudou fora do app e espera confirmação.
    case identityChanged(from: String, to: String)

    /// Texto sem a identidade, para erros guardados na conversa.
    public var error: NormalizedError {
        switch self {
        case .removed:
            NormalizedError(code: "account-removed", message: AppText("core.thisConversationsAccountWasRemoved", "A conta desta conversa foi removida."),
                            recovery: AppText("core.linkTheAccountAgainOrOpen", "Vincule a conta de novo ou abra uma conversa nova com outra conta."))
        case .needsConnection:
            NormalizedError(code: "account-disconnected", message: AppText("core.thisConversationsAccountIsntConnected", "A conta desta conversa não está conectada."),
                            recovery: AppText("core.reconnectTheAccountOrOpenA", "Reconecte a conta ou abra uma conversa nova com outra conta."))
        case .identityChanged:
            NormalizedError(code: "account-identity-changed", message: AppText("core.thisAccountsLoginChangedOutsideThe", "O login desta conta mudou fora do app."),
                            recovery: AppText("core.confirmTheNewIdentityBeforeThe", "Confirme a nova identidade antes do próximo turno."))
        }
    }
}

/// O que as conversas precisam saber das contas.
@MainActor
public protocol AgentAccountsSource: AnyObject {
    /// Runtime da conta conectada. Nunca devolve o de outra conta.
    func runtime(for ref: AgentAccountRef) -> (any AgentRuntimePort)?
    func block(_ ref: AgentAccountRef) -> AgentAccountBlock?
    func name(of ref: AgentAccountRef) -> String
    /// O mesmo nome para mostrar: o de fábrica acompanha o idioma.
    func nameText(of ref: AgentAccountRef) -> AppText
    func hasSeveral(_ provider: ConnectorID) -> Bool
    func hasAccountHistory(_ provider: ConnectorID) -> Bool
    func defaultAccount(of provider: ConnectorID) -> AccountID
    func isRemoved(_ ref: AgentAccountRef) -> Bool
    /// O agente informa de quem é o login desta conta, então dá para conferi-lo antes de um turno.
    func checksLogin(_ ref: AgentAccountRef) -> Bool
    /// Relê o login agora. Devolve por que nada pode ser enviado; `nil` se a conta continua a mesma.
    func verifyLogin(_ ref: AgentAccountRef) async -> NormalizedError?
    /// O mesmo erro sem a pasta e a identidade da conta.
    func redacting(_ error: NormalizedError, for ref: AgentAccountRef) -> NormalizedError
}

extension AgentAccountsSource {
    public func nameText(of ref: AgentAccountRef) -> AppText { .verbatim(name(of: ref)) }
}

/// Cadastro, conexão e identidade das contas de cada agente. O perfil padrão continua no `ConnectorsController`;
/// as demais contas têm conector, estado e ações próprios aqui.
@MainActor
@Observable
public final class AgentAccountsController: AgentAccountsSource {
    public private(set) var book: AgentAccountBook
    private var states: [AgentAccountRef: ConnectionState] = [:]
    private var busyAccounts: Set<AgentAccountRef> = []
    /// Identidade nova, à espera de confirmação.
    private var pendingIdentities: [AgentAccountRef: ConnectionDetails] = [:]

    @ObservationIgnored private let connectors: ConnectorsController
    @ObservationIgnored private let root: String
    @ObservationIgnored private let folders: AccountFolders
    @ObservationIgnored private var instances: [AgentAccountRef: any AgentAccountConnector] = [:]
    /// Configuração não secreta do agente (caminho da CLI…), a mesma para todas as contas.
    @ObservationIgnored public var configuration: @MainActor (ConnectorID) -> [String: String] = { _ in [:] }
    /// O cadastro mudou (para persistência).
    @ObservationIgnored public var onBookChange: ((AgentAccountBook) -> Void)?
    /// O estado de uma conta adicional mudou.
    @ObservationIgnored public var onStateChange: ((AgentAccountRef, ConnectionState) -> Void)?
    /// Uma conta ganhou um runtime. Chamado uma vez por runtime.
    @ObservationIgnored public var onRuntime: ((any AgentRuntimePort, AgentAccountRef) -> Void)?
    /// O login de uma conta passou a ser outro: o que se sabia dela não vale mais.
    @ObservationIgnored public var onIdentityChange: ((AgentAccountRef) -> Void)?

    public init(connectors: ConnectorsController, book: AgentAccountBook, root: String, folders: AccountFolders = .local) {
        self.connectors = connectors
        self.book = book
        self.root = root
        self.folders = folders
    }

    // MARK: Consulta

    public func accounts(of provider: ConnectorID) -> [AgentAccount] { book.accounts(of: provider) }
    public func hasAccountHistory(_ provider: ConnectorID) -> Bool { book.accountsWithHistory(of: provider).count > 1 }
    public func hasSeveral(_ provider: ConnectorID) -> Bool { book.hasSeveral(provider) }
    public func defaultAccount(of provider: ConnectorID) -> AccountID { book.defaultAccount(of: provider) }
    public func name(of ref: AgentAccountRef) -> String { book.name(of: ref) }
    public func nameText(of ref: AgentAccountRef) -> AppText { book.nameText(of: ref) }
    public func isRemoved(_ ref: AgentAccountRef) -> Bool { book.isRemoved(ref) }

    /// O agente aceita outra conta, mesmo antes de a principal conectar.
    public func acceptsSeveral(_ provider: ConnectorID) -> Bool {
        port(provider) != nil && connectors.registry.connector(provider)?.port((any AgentRuntimePort).self)?.runtimeCapabilities.multipleAccounts == true
    }

    public func accountNotice(_ provider: ConnectorID) -> AppText? { port(provider)?.accountNotice }

    public func redacting(_ error: NormalizedError, for ref: AgentAccountRef) -> NormalizedError {
        guard let account = book.account(ref) else { return error }
        return error.mapping(account.redacting)
    }

    public func state(_ ref: AgentAccountRef) -> ConnectionState {
        ref.isMain ? connectors.states[ref.providerID] ?? .checking : states[ref] ?? .disconnected
    }

    public func isBusy(_ ref: AgentAccountRef) -> Bool {
        ref.isMain ? connectors.busy.contains(ref.providerID) : busyAccounts.contains(ref)
    }

    public func connector(_ ref: AgentAccountRef) -> (any WorkstationConnector)? {
        ref.isMain ? connectors.registry.connector(ref.providerID) : instances[ref]
    }

    public func runtime(for ref: AgentAccountRef) -> (any AgentRuntimePort)? {
        if ref.isMain {
            guard connectors.isEnabled(ref.providerID), connectors.states[ref.providerID]?.isEstablished == true else { return nil }
            return connectors.registry.connector(ref.providerID)?.port((any AgentRuntimePort).self)
        }
        guard !book.isRemoved(ref), states[ref]?.isEstablished == true else { return nil }
        return instances[ref]
    }

    /// Runtimes conectados, na ordem dos agentes e com a principal primeiro.
    public func runtimes(only visible: Set<ConnectorID>? = nil) -> [(ref: AgentAccountRef, runtime: any AgentRuntimePort)] {
        connectors.descriptors.filter { $0.kind == .agent && visible?.contains($0.id) != false }.flatMap { descriptor in
            book.accounts(of: descriptor.id).compactMap { account in runtime(for: account.ref).map { (account.ref, $0) } }
        }
    }

    public func block(_ ref: AgentAccountRef) -> AgentAccountBlock? {
        if book.isRemoved(ref) { return .removed }
        if let new = pendingIdentities[ref] { return .identityChanged(from: book.account(ref)?.identity ?? "", to: new.identity ?? "") }
        // Com uma conta só, vale o aviso de agente desconectado que já existia.
        guard book.hasSeveral(ref.providerID) || !ref.isMain, runtime(for: ref) == nil, state(ref) != .checking else { return nil }
        return .needsConnection
    }

    // MARK: Cadastro

    /// Cria a conta numa pasta nova do app ou vincula uma pasta existente, sem mexer no conteúdo dela.
    @discardableResult
    public func add(to provider: ConnectorID, name: String, existingFolder: String? = nil) async throws -> AgentAccountRef {
        guard let port = port(provider) else { throw AgentAccountBook.Failure.unknownAccount }
        let id = AccountID()
        let folder: String
        if let existingFolder {
            folder = AgentAccountBook.standard((existingFolder.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath)
            if let main = port.defaultAccountFolder, AgentAccountBook.standard(main) == folder { throw AgentAccountBook.Failure.folderInUse }
            guard folders.exists(folder) else { throw AgentAccountBook.Failure.invalidFolder }
        } else {
            folder = "\(root)/\(provider.rawValue)/\(id.rawValue)"
        }
        // Valida antes de criar qualquer pasta.
        var draft = book
        let ref = try draft.add(to: provider, name: name, folder: folder, id: id)
        if existingFolder == nil {
            try folders.create(folder)
            try port.prepareAccountFolder(folder)
        }
        // O cadastro pode ter mudado por outra ação; refaz sobre o atual.
        try book.add(to: provider, name: name, folder: folder, id: id)
        bookChanged()
        if let connector = instance(ref) {
            await configure(connector, provider)
            await apply(await prerequisitesAndState(connector), to: ref)
        }
        return ref
    }

    public func rename(_ ref: AgentAccountRef, to name: String) throws {
        try book.rename(ref, to: name)
        bookChanged()
    }

    public func setDefault(_ ref: AgentAccountRef) {
        book.setDefault(ref)
        bookChanged()
    }

    /// Desfaz o vínculo: encerra os processos da conta, sem logout na CLI e sem apagar a pasta.
    public func remove(_ ref: AgentAccountRef) async {
        guard !ref.isMain, !book.isRemoved(ref) else { return }
        book.setEnabled(false, for: ref)
        book.remove(ref)
        pendingIdentities[ref] = nil
        bookChanged()
        if let connector = instances[ref] { states[ref] = await connector.disconnect() }
        onStateChange?(ref, state(ref))
    }

    /// Vincula de novo uma conta removida, na mesma pasta.
    public func relink(_ ref: AgentAccountRef) async {
        guard book.account(ref) != nil, book.isRemoved(ref) else { return }
        book.restore(ref)
        bookChanged()
        await run(.connect, on: ref)
    }

    public func confirmIdentity(_ ref: AgentAccountRef) {
        guard let new = pendingIdentities.removeValue(forKey: ref), state(ref).isEstablished else { return }
        book.setIdentity(new.identity, of: ref)
        if ref.isMain { connectors.confirmDetails(new, for: ref.providerID) }
        else { states[ref] = .ready(new) }
        bookChanged()
    }

    // MARK: Conexão

    public func run(_ action: ConnectorAction, on ref: AgentAccountRef) async {
        guard !ref.isMain else { return await connectors.run(action, on: ref.providerID) }
        guard !book.isRemoved(ref), let connector = instance(ref), busyAccounts.insert(ref).inserted else { return }
        defer { busyAccounts.remove(ref) }
        await configure(connector, ref.providerID)
        let state = switch action {
        case .connect: await connector.connect()
        case .testConnection: await connector.testConnection()
        case .reconnect: await connector.reconnect()
        case .disconnect: await connector.disconnect()
        }
        // A conta pode ter sido removida durante o login.
        guard !book.isRemoved(ref) else {
            states[ref] = await connector.disconnect()
            return
        }
        if action == .disconnect {
            book.setEnabled(false, for: ref)
            bookChanged()
        } else if state.isEstablished {
            book.setEnabled(true, for: ref)
            bookChanged()
        }
        await apply(state, to: ref)
    }

    /// Lê o estado das contas adicionais ao abrir o app. A que foi desconectada continua assim, sem ser consultada.
    public func refreshAll() async {
        let refs = connectors.descriptors.filter { $0.kind == .agent }.flatMap { book.accounts(of: $0.id) }.map(\.ref).filter { !$0.isMain }
        for ref in refs where instance(ref) != nil && book.account(ref)?.isEnabled == true { states[ref] = .checking }
        await withTaskGroup(of: Void.self) { group in
            for ref in refs { group.addTask { await self.refresh(ref) } }
        }
    }

    private func refresh(_ ref: AgentAccountRef) async {
        guard let connector = instance(ref) else { return }
        await configure(connector, ref.providerID)
        guard book.account(ref)?.isEnabled == true else {
            states[ref] = .disconnected
            return
        }
        await apply(await prerequisitesAndState(connector), to: ref)
    }

    /// Relê as contas conectadas para notar um login trocado ou encerrado fora do app. Sem mudança, ninguém é avisado.
    public func recheck() async {
        let refs = connectors.descriptors.filter { $0.kind == .agent }.flatMap { book.accounts(of: $0.id) }.map(\.ref)
            .filter { runtime(for: $0) != nil && !isBusy($0) }
        await withTaskGroup(of: Void.self) { group in
            for ref in refs { group.addTask { await self.recheck(ref) } }
        }
    }

    /// Relê o login a cada aviso, com um intervalo entre as leituras. O que chega durante uma leitura ou um intervalo vira
    /// uma leitura só: a sequência de origem pode guardar os avisos, e cada um abriria todas as CLIs de novo.
    public func recheck(on signals: sending some AsyncSequence<Void, Never>, pause: @Sendable () async -> Void) async {
        let (pending, input) = AsyncStream.makeStream(of: Void.self, bufferingPolicy: .bufferingNewest(1))
        let receiving = Task {
            for await _ in signals { input.yield() }
            input.finish()
        }
        defer { receiving.cancel() }
        for await _ in pending {
            await recheck()
            await pause()
        }
    }

    private func recheck(_ ref: AgentAccountRef) async {
        guard let connector = connector(ref) else { return }
        let state = await connector.loginState()
        // Uma ação do usuário durante a leitura vale mais que ela.
        guard runtime(for: ref) != nil, !isBusy(ref), state != .checking else { return }
        if state.isEstablished { return noteIdentity(state, of: ref) }
        // Uma leitura que falhou não desconecta ninguém. Com uma conta só, nem o login encerrado: o próprio turno avisa.
        guard book.hasSeveral(ref.providerID), state == .loginRequired || state == .sessionExpired else { return }
        if ref.isMain {
            await connectors.refresh(ref.providerID)
        } else {
            await apply(state, to: ref)
        }
    }

    public func checksLogin(_ ref: AgentAccountRef) -> Bool { book.account(ref)?.identity?.isEmpty == false }

    /// O login pode mudar no Terminal a qualquer momento, e a CLI usaria o novo sem avisar. Na dúvida, nada é enviado.
    public func verifyLogin(_ ref: AgentAccountRef) async -> NormalizedError? {
        guard checksLogin(ref), let connector = connector(ref) else { return nil }
        let state = await connector.loginState()
        // A conta pode ter sido removida, desconectada ou bloqueada durante a leitura.
        if let block = block(ref) { return block.error }
        guard runtime(for: ref) != nil else { return AgentAccountBlock.needsConnection.error }
        if state.isEstablished {
            guard state.details?.identity?.isEmpty == false else { return Self.unverifiedLogin }
            noteIdentity(state, of: ref)
            return block(ref)?.error
        }
        guard state == .loginRequired || state == .sessionExpired else { return Self.unverifiedLogin }
        // Sem login não há outra conta que possa receber o turno. Com uma conta só, o próprio agente avisa.
        guard book.hasSeveral(ref.providerID) else { return nil }
        if ref.isMain { await connectors.refresh(ref.providerID) } else { await apply(state, to: ref) }
        return block(ref)?.error ?? Self.unverifiedLogin
    }

    private static let unverifiedLogin = NormalizedError(
        code: "account-login-unverified", message: AppText("core.couldntVerifyThisAccountsLoginNothing", "Não foi possível conferir o login desta conta. Nada foi enviado."),
        recovery: AppText("core.sendAgainOrTestTheConnection", "Envie de novo ou teste a conexão em Configurações → Conectores."))

    /// Estado do perfil padrão, mantido pelo `ConnectorsController`.
    public func noteMainState(_ provider: ConnectorID, _ state: ConnectionState) {
        noteIdentity(state, of: AgentAccountRef(provider, .main))
    }

    public func applyConfiguration(to provider: ConnectorID) async {
        for account in book.accounts(of: provider) where !account.ref.isMain {
            guard let connector = instances[account.ref] else { continue }
            await configure(connector, provider)
            if account.isEnabled { await apply(await prerequisitesAndState(connector), to: account.ref) }
        }
    }

    private func prerequisitesAndState(_ connector: any WorkstationConnector) async -> ConnectionState {
        let prerequisite = await connector.checkPrerequisites()
        switch prerequisite {
        case .toolMissing, .incompatibleVersion, .unavailable: return prerequisite
        default: return await connector.currentState()
        }
    }

    private func apply(_ state: ConnectionState, to ref: AgentAccountRef) async {
        guard !book.isRemoved(ref) else { return }
        states[ref] = state
        noteIdentity(state, of: ref)
        onStateChange?(ref, state)
    }

    private func noteIdentity(_ state: ConnectionState, of ref: AgentAccountRef) {
        guard let details = state.details, let identity = details.identity, !identity.isEmpty else {
            if !state.isEstablished { pendingIdentities[ref] = nil }
            return
        }
        guard let known = book.account(ref)?.identity else {
            book.setIdentity(identity, of: ref)
            bookChanged()
            return
        }
        if known == identity {
            if pendingIdentities[ref] != nil { pendingIdentities[ref] = nil }
        } else if pendingIdentities[ref]?.identity != identity {
            pendingIdentities[ref] = details
            onIdentityChange?(ref)
        }
    }

    private func port(_ provider: ConnectorID) -> (any AgentAccountsPort)? {
        connectors.registry.connector(provider)?.port((any AgentAccountsPort).self)
    }

    private func instance(_ ref: AgentAccountRef) -> (any AgentAccountConnector)? {
        if let known = instances[ref] { return known }
        guard let folder = book.account(ref)?.folder, let port = port(ref.providerID) else { return nil }
        let connector = port.makeAccount(folder: folder)
        instances[ref] = connector
        onRuntime?(connector, ref)
        return connector
    }

    private func configure(_ connector: any WorkstationConnector, _ provider: ConnectorID) async {
        await connector.port((any ConnectorConfigurable).self)?.apply(configuration: configuration(provider))
    }

    private func bookChanged() { onBookChange?(book) }
}
