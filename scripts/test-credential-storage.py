"""Confere a regra e a composição de credenciais sem acessar o Keychain ou provedores."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]
ADAPTERS = "Packages/WorkstationCore/Sources/Adapters"


def read(path):
    return (ROOT / path).read_text(encoding="utf-8")


class CredentialStorageTests(unittest.TestCase):
    def test_policy_covers_all_app_managed_credentials_and_cli_delegation(self):
        policy = read("AGENTS.md").split("### Credenciais no código\n", 1)[1].split("\n### ", 1)[0]
        self.assertRegex(policy, r"(?i)toda credencial gerenciada pelo app[^\n]+Keychain do macOS")
        self.assertRegex(policy, r"(?i)cache[^\n]+exclusivamente no Keychain")
        self.assertRegex(policy, r"(?i)autenticação delegada [àa] (?:uma )?CLI")

    def test_azure_production_uses_keychain_and_simulation_uses_memory(self):
        source = read("App/Composition/AppComposition.swift")
        source = re.sub(r"//[^\n]*", "", source)
        production, marker, simulation = source.partition("if uiTesting && simulatedAzure")
        self.assertTrue(marker, "O Azure DevOps simulado deve ficar na composição de testes.")
        self.assertIsNotNone(re.search(
            r'AzureDevOpsConnector\s*\(\s*secrets:\s*KeychainSecretStore\s*\(',
            production,
        ), "O Azure DevOps de produção deve receber o armazenamento do Keychain.")
        self.assertNotIn("InMemorySecretStore", production)
        self.assertIsNotNone(re.search(
            r'AzureDevOpsConnector\s*\(\s*http:\s*SimulatedAzureHTTP\(\)\s*,\s*'
            r'secrets:\s*InMemorySecretStore\(\)',
            simulation,
        ), "O Azure DevOps simulado deve receber somente dublês.")

    def test_teams_uses_the_sdk_with_the_apps_keychain_group(self):
        composition = read("App/Composition/AppComposition.swift")
        provider = read("App/Composition/MSALTokenProvider.swift")
        self.assertIsNotNone(re.search(r'TeamsConnector\s*\(\s*tokens:\s*MSALTokenProvider\(\)', composition))
        self.assertIsNotNone(re.search(
            r'config\.cacheConfig\.keychainSharingGroup\s*=\s*Bundle\.main\.bundleIdentifier\b'
            r'[^\n]*\n\s*application\s*=\s*try\s+MSALPublicClientApplication\(configuration:\s*config\)',
            provider,
        ), "O cache do MSAL deve usar o grupo privado do app antes de inicializar o SDK.")

    def test_foundation_subprocesses_sanitize_the_final_environment(self):
        for path in ["Process/ProcessRunner.swift", "Process/JSONRPC.swift", "GitHubCopilot/CopilotQuota.swift"]:
            with self.subTest(path=path):
                source = read(f"{ADAPTERS}/{path}")
                self.assertRegex(source, r"process\.environment\s*=\s*EnvironmentSanitizer\.sanitize\(")
        runner = read(f"{ADAPTERS}/Process/ProcessRunner.swift")
        self.assertRegex(
            runner,
            r"process\.environment\s*=\s*EnvironmentSanitizer\.sanitize\(environment\.merging\(extra\)",
        )

    def test_posix_subprocesses_sanitize_the_final_environment(self):
        shell = read(f"{ADAPTERS}/SidePanel/LocalShellCommand.swift")
        terminal = read(f"{ADAPTERS}/SidePanel/PseudoTerminal.swift")
        self.assertRegex(
            shell,
            r"func childEnvironment[^\n]+\n\s*EnvironmentSanitizer\.sanitize\(environment\.merging\(",
        )
        self.assertRegex(terminal, r"let envp\s*=\s*EnvironmentSanitizer\.sanitize\(env\)\.map")

    def test_sanitizer_blocks_provider_specific_credential_names(self):
        source = read(f"{ADAPTERS}/EnvironmentSanitizer.swift")
        for name in ["PGPASSWORD", "MYSQL_PWD", "REDISCLI_AUTH", "DOCKER_AUTH_CONFIG"]:
            with self.subTest(name=name):
                self.assertIn(f'"{name}"', source)


if __name__ == "__main__":
    unittest.main()
