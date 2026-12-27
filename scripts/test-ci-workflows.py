"""Confere os gatilhos dos workflows e onde a suíte completa roda no GitHub Actions."""
from pathlib import Path
import re
import unittest

ROOT = Path(__file__).resolve().parents[1] / ".github/workflows"


class CIWorkflowTests(unittest.TestCase):
    def test_pr_suite_runs_only_for_open_or_updated_pull_requests(self):
        workflow = (ROOT / "tests.yml").read_text()
        triggers = re.search(r"^on:\n((?: +[^\n]+\n)+)", workflow, re.M)
        self.assertIsNotNone(triggers)
        self.assertEqual(
            triggers[1],
            "  pull_request:\n    types: [opened, synchronize, reopened]\n",
        )
        self.assertIn("permissions:\n  contents: read\n", workflow)
        self.assertIn("persist-credentials: false", workflow)
        self.assertNotIn("secrets.", workflow)
        self.assertIn("runs-on: xcode-27", workflow)
        self.assertRegex(workflow, r"- run: scripts/test\.sh\n\s+timeout-minutes: \d+")

    def test_release_runs_without_tests_only_on_tag_or_manual_dispatch(self):
        workflow = (ROOT / "release.yml").read_text()
        triggers = re.search(r"^on:\n((?: +[^\n]+\n)+)", workflow, re.M)
        self.assertIsNotNone(triggers)
        self.assertEqual(triggers[1], "  push:\n    tags: ['v*']\n  workflow_dispatch:\n")
        self.assertNotRegex(workflow, r"scripts/test[-.]")
        self.assertNotIn("gitleaks", workflow)
        self.assertLess(
            workflow.index("- run: scripts/build-release.sh"),
            workflow.index("- name: Importar o certificado"),
        )

    def test_security_runs_on_branches_and_pull_requests_but_not_on_tags(self):
        workflow = (ROOT / "security.yml").read_text()
        triggers = re.search(r"^on:\n((?: +[^\n]+\n)+)", workflow, re.M)
        self.assertIsNotNone(triggers)
        self.assertEqual(
            triggers[1],
            "  push:\n    branches: ['**']\n  pull_request:\n  workflow_dispatch:\n",
        )

    def test_security_does_not_wait_for_a_macos_runner(self):
        # A fila de runners macOS já derrubou o job antes do primeiro passo. Nada nele depende do macOS.
        workflow = (ROOT / "security.yml").read_text()
        self.assertEqual(re.findall(r"runs-on: (.+)", workflow), ["ubuntu-24.04"])
        self.assertNotIn("brew", workflow)

    def test_security_checks_gitleaks_before_using_it(self):
        workflow = (ROOT / "security.yml").read_text()
        self.assertRegex(workflow, r"GITLEAKS_VERSION: \d+\.\d+\.\d+\n")
        self.assertRegex(workflow, r"GITLEAKS_SHA256: [0-9a-f]{64}\n")
        commands = ["set -euo pipefail", "curl ", "sha256sum --check --strict", "tar -x", '>> "$GITHUB_PATH"', "- run: gitleaks git "]
        for command in commands:
            self.assertEqual(workflow.count(command), 1, command)
        positions = [workflow.index(command) for command in commands]
        self.assertEqual(positions, sorted(positions))

    def test_security_keeps_every_check_and_minimal_permissions(self):
        workflow = (ROOT / "security.yml").read_text()
        self.assertEqual(re.findall(r"^      - run: (.+)$", workflow, re.M), [
            'gitleaks git --no-banner --redact --config .gitleaks.toml --log-opts="--all"',
            "python3 scripts/test-publication.py",
            "python3 scripts/test-protected-files.py",
            "python3 scripts/test-repository.py",
            "python3 scripts/test-credential-storage.py",
            "scripts/hooks/pre-commit",
        ])
        self.assertEqual(re.findall(r"permissions:\n((?: +.+\n)+)", workflow), ["  contents: read\n"])
        self.assertIn("fetch-depth: 0", workflow)
        self.assertIn("persist-credentials: false", workflow)
        self.assertNotIn("secrets.", workflow)
        # Nenhuma etapa pode ser pulada nem falhar em silêncio.
        self.assertNotRegex(workflow, r"continue-on-error|\bif:")
        for action in re.findall(r"uses: (\S+)", workflow):
            self.assertRegex(action, r"@[0-9a-f]{40}$")


if __name__ == "__main__":
    unittest.main()
