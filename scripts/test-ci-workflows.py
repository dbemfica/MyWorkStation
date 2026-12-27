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


if __name__ == "__main__":
    unittest.main()
