"""Confere o que acompanha o código público: avisos de licença, links internos e origem das marcas."""
from pathlib import Path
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


if __name__ == "__main__":
    unittest.main()
