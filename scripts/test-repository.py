"""Confere o que acompanha o código público: avisos de licença, links internos e origem das marcas."""
import base64
from pathlib import Path
import plistlib
import re
import unittest

ROOT = Path(__file__).resolve().parents[1]


class RepositoryTests(unittest.TestCase):
    def test_license_and_notices_ship_with_the_app(self):
        project = (ROOT / "project.yml").read_text()
        for name in ("LICENSE", "THIRD_PARTY_NOTICES.md"):
            with self.subTest(name=name):
                self.assertTrue((ROOT / name).is_file())
                self.assertIn(f"- path: {name}\n        buildPhase: resources", project)
        self.assertIn("Microsoft Corporation", (ROOT / "THIRD_PARTY_NOTICES.md").read_text())

    def test_updates_are_manual_and_signed(self):
        with (ROOT / "App/Resources/Info.plist").open("rb") as file:
            info = plistlib.load(file)
        for key in ("SUEnableAutomaticChecks", "SUAutomaticallyUpdate"):
            self.assertIs(info[key], False, key)
        for key in ("SUVerifyUpdateBeforeExtraction", "SURequireSignedFeed", "SURequireFeedBundleIdentifier"):
            self.assertIs(info[key], True, key)
        self.assertTrue(info["SUFeedURL"].startswith("https://"))
        self.assertIn("Sparkle", (ROOT / "THIRD_PARTY_NOTICES.md").read_text())

    def test_update_public_key_is_configured(self):
        # Sem a chave pública, o app não busca atualizações e o appcast não é gerado.
        declared = re.search(r'^ +SUPublicEDKey: "([^"]*)"$', (ROOT / "project.yml").read_text(), re.M)
        self.assertIsNotNone(declared)
        with (ROOT / "App/Resources/Info.plist").open("rb") as file:
            info = plistlib.load(file)
        self.assertTrue(info["SUPublicEDKey"] == declared[1], "rode xcodegen generate")
        size = len(base64.b64decode(declared[1], validate=True))
        self.assertEqual(size, 32, "SUPublicEDKey precisa ser uma chave Ed25519 em Base64")

    def test_update_key_reaches_only_its_step(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        self.assertEqual(workflow.count("secrets.SPARKLE_PRIVATE_KEY"), 1)
        step = next(part for part in workflow.split("\n      - ") if "secrets.SPARKLE_PRIVATE_KEY" in part)
        self.assertIn("| scripts/generate-appcast.sh", step)

    def test_documents_point_to_existing_files(self):
        for name in ("README.md", "AGENTS.md", "SECURITY.md"):
            text = (ROOT / name).read_text()
            links = re.findall(r"\]\((?!https?://|#)([^)#]+)", text) + re.findall(r"`((?:docs|scripts|Config)/[\w./-]+)`", text)
            for link in links:
                if link == "Config/Signing.local.xcconfig":
                    continue  # arquivo local, criado por quem compila
                with self.subTest(document=name, link=link):
                    self.assertTrue((ROOT / link).exists())

    def test_vector_marks_have_no_source_comments(self):
        for path in (ROOT / "App/Resources/Assets.xcassets").rglob("*.svg"):
            with self.subTest(path=path.parent.name):
                self.assertNotIn("<!--", path.read_text())

    def test_release_test_step_fails_before_the_job_limit(self):
        # Um teste travado não pode ocupar o runner até o limite do job inteiro.
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        job = re.search(r"^    timeout-minutes: (\d+)$", workflow, re.M)
        step = re.search(r"^      - run: scripts/test\.sh\n        timeout-minutes: (\d+)$", workflow, re.M)
        self.assertIsNotNone(job)
        self.assertIsNotNone(step, "scripts/test.sh precisa de timeout-minutes próprio")
        self.assertLess(int(step[1]), int(job[1]))

    def test_info_plist_matches_the_project_version(self):
        # A versão da tag é comparada com o Info.plist, gerado a partir do project.yml.
        project = (ROOT / "project.yml").read_text()
        with (ROOT / "App/Resources/Info.plist").open("rb") as file:
            info = plistlib.load(file)
        for key in ("CFBundleShortVersionString", "CFBundleVersion"):
            with self.subTest(key=key):
                declared = re.search(rf'^ +{key}: "([^"]+)"$', project, re.M)
                self.assertIsNotNone(declared)
                self.assertEqual(info[key], declared[1], "rode xcodegen generate")


if __name__ == "__main__":
    unittest.main()
