import Foundation
import Sparkle
import Testing
import Domain
import Application
import Adapters
import TestSupport

@MainActor
@Suite("Atualização do app: Sparkle e modelo")
struct AppUpdateAppTests {
    private func make() -> (SparkleUpdater, () -> [AppUpdateState]) {
        final class Box { var states: [AppUpdateState] = [] }
        let updater = SparkleUpdater(), box = Box()
        updater.onChange = { box.states.append($0) }
        return (updater, { box.states })
    }

    @Test("baixa e prepara sozinho, mas só instala no clique final")
    func fullFlow() {
        let (updater, states) = make()
        var found: [SPUUserUpdateChoice] = [], ready: [SPUUserUpdateChoice] = []
        updater.found(version: "9.0", isInformationOnly: false, isInstalling: false) { found.append($0) }
        #expect(found == [.install])
        updater.showDownloadInitiated {}
        updater.showDownloadDidReceiveExpectedContentLength(200)
        updater.showDownloadDidReceiveData(ofLength: 100)
        updater.showDownloadDidStartExtractingUpdate()
        updater.showReady { ready.append($0) }
        #expect(ready.isEmpty)
        #expect(states().suffix(3) == [.downloading(version: "9.0", percent: 50), .preparing(version: "9.0"), .ready(version: "9.0")])
        updater.install()
        #expect(ready == [.install])
    }

    @Test("uma versão já preparada também espera o clique final")
    func resumedInstall() {
        let (updater, states) = make()
        var choices: [SPUUserUpdateChoice] = []
        updater.found(version: "9.0", isInformationOnly: false, isInstalling: true) { choices.append($0) }
        #expect(choices.isEmpty)
        #expect(states() == [.ready(version: "9.0")])
        updater.install()
        #expect(choices == [.install])
    }

    @Test("depois de cancelar a saída, o botão pede para sair de novo")
    func retriesQuit() {
        let (updater, _) = make()
        var retries = 0
        updater.found(version: "9.0", isInformationOnly: false, isInstalling: true) { _ in }
        updater.install()
        updater.showInstallingUpdate(withApplicationTerminated: false) { retries += 1 }
        updater.install()
        #expect(retries == 1)
    }

    @Test("versão só informativa não é instalada")
    func informationOnly() {
        let (updater, states) = make()
        var choices: [SPUUserUpdateChoice] = []
        updater.found(version: "9.0", isInformationOnly: true, isInstalling: false) { choices.append($0) }
        #expect(choices == [.dismiss])
        #expect(states().last?.action == .check)
    }

    @Test("o fim da sessão preserva o resultado e desfaz uma etapa interrompida")
    func dismissal() {
        let (updater, states) = make()
        updater.showUpdateNotFoundWithError(NSError(domain: SUSparkleErrorDomain, code: 1001)) {}
        updater.dismissUpdateInstallation()
        #expect(states() == [.upToDate])
        updater.showDownloadDidStartExtractingUpdate()
        updater.dismissUpdateInstallation()
        #expect(states().last == .idle)
    }

    @Test("falhas orientam a pessoa e não mostram credenciais")
    func errors() {
        func normalized(_ code: Int, _ text: String = "x") -> NormalizedError {
            SparkleUpdater.normalized(NSError(domain: SUSparkleErrorDomain, code: code, userInfo: [NSLocalizedDescriptionKey: text]))
        }
        for code in [1003, 1005, 4012] { #expect(normalized(code).recovery?.contains("Aplicativos") == true) }
        #expect(normalized(2001).recovery?.contains("conexão") == true)
        #expect(normalized(3001).message.contains("verificação de segurança"))
        // O Sparkle embrulha a recusa da assinatura num erro genérico de instalação.
        let wrapped = NSError(domain: SUSparkleErrorDomain, code: 4005, userInfo: [
            NSLocalizedDescriptionKey: "improperly signed", NSUnderlyingErrorKey: NSError(domain: SUSparkleErrorDomain, code: 3002)])
        #expect(SparkleUpdater.normalized(wrapped).message.contains("verificação de segurança"))
        #expect(normalized(4005, "english text").message.hasPrefix("A instalação não foi concluída."))
        let secret = "gh" + "p_" + String(repeating: "a", count: 30)
        let shown = normalized(4005, "falha \(secret)")
        #expect(!shown.message.contains(secret) && shown.recovery?.contains(secret) == false)
    }

    @Test("um erro do servidor não culpa a conexão", arguments: [404, 503])
    func serverError(status: Int) {
        // O Sparkle só informa o código HTTP no texto do erro mais interno, dentro de dois erros genéricos.
        let shown = SparkleUpdater.normalized(downloadError(causedBy: NSError(domain: SUSparkleErrorDomain, code: 2001, userInfo: [
            NSLocalizedDescriptionKey: "A network error occurred while downloading https://exemplo.test/appcast.xml. x (\(status))"])))
        #expect(shown.message == "A atualização não está disponível no momento.")
        #expect(shown.recovery == "O servidor respondeu com o erro \(status). Tente de novo mais tarde.")
    }

    @Test("uma falha de rede continua pedindo para conferir a conexão")
    func networkError() {
        let shown = SparkleUpdater.normalized(downloadError(causedBy: NSError(
            domain: NSURLErrorDomain, code: NSURLErrorNotConnectedToInternet, userInfo: [NSLocalizedDescriptionKey: "offline (404)"])))
        #expect(shown.message == "Não foi possível baixar a atualização.")
        #expect(shown.recovery?.contains("conexão") == true)
    }

    private func downloadError(causedBy cause: NSError) -> NSError {
        (0..<2).reduce(cause) { inner, _ in
            NSError(domain: SUSparkleErrorDomain, code: 2001, userInfo: [NSLocalizedDescriptionKey: "x", NSUnderlyingErrorKey: inner])
        }
    }

    @Test("sem chave pública, a busca avisa em vez de iniciar o Sparkle")
    func missingKey() {
        let (updater, states) = make()
        updater.check()
        guard case .failed(let error)? = states().last else { Issue.record("deveria falhar"); return }
        #expect(error.code == "update-key")
    }

    @Test("abrir o app não busca atualizações, e cancelar a saída devolve o botão")
    func modelStartsQuietly() async throws {
        let model = await TestModel.make()
        let fake = try #require(model.composition.updater as? FakeAppUpdater)
        #expect(fake.checks == 0)
        model.updates.check()
        fake.send(.ready(version: "9.0"))
        model.updates.install()
        model.updates.quitCancelled()
        #expect(model.updates.state == .ready(version: "9.0"))
    }

    @Test("o aviso conta o que será interrompido")
    func warning() {
        #expect(AppModel.restartWarning(sessions: 0, commands: 0) == nil)
        #expect(AppModel.restartWarning(sessions: 1, commands: 0) == "1 sessão em execução será interrompida.")
        #expect(AppModel.restartWarning(sessions: 2, commands: 0) == "2 sessões em execução serão interrompidas.")
        #expect(AppModel.restartWarning(sessions: 0, commands: 1) == "1 comando em execução será interrompido.")
        #expect(AppModel.restartWarning(sessions: 1, commands: 2) == "1 sessão e 2 comandos em execução serão interrompidos.")
    }
}
