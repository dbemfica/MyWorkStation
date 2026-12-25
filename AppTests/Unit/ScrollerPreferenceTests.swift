import AppKit
import Testing

@MainActor
@Suite("Preferência da barra de rolagem")
struct ScrollerPreferenceTests {
    @Test("vale só neste processo, sem gravar nas preferências do app nem do sistema")
    func appliesOnlyToThisProcess() {
        let key = ScrollerPreference.key
        let bundle = Bundle.main.bundleIdentifier ?? ProcessInfo.processInfo.processName
        let saved = UserDefaults.standard.persistentDomain(forName: bundle)?[key] as? String
        let system = UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? String

        ScrollerPreference.useOverlay()

        #expect(UserDefaults.standard.string(forKey: key) == "WhenScrolling")
        #expect(UserDefaults.standard.persistentDomain(forName: bundle)?[key] as? String == saved)
        #expect(UserDefaults.standard.persistentDomain(forName: UserDefaults.globalDomain)?[key] as? String == system)
    }
}
