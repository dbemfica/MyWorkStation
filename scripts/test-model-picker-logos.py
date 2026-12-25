"""Verifica o vínculo entre as marcas do seletor e o catálogo do app."""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ModelPickerLogosTest(unittest.TestCase):
    def test_company_marks(self):
        picker = (ROOT / "App/Features/ModelPicker/ModelPickerView.swift").read_text()
        assets = ROOT / "App/Resources/Assets.xcassets"
        for connector, logo in (
            ("codex", "OpenAIMark"),
            ("claude-code", "AnthropicMark"),
            ("github-copilot", "GitHubMark"),
        ):
            with self.subTest(connector=connector):
                self.assertTrue(f'case ConnectorID("{connector}"): "{logo}"' in picker,
                                f"Marca esperada para {connector}: {logo}")
                imageset = assets / f"{logo}.imageset"
                info = json.loads((imageset / "Contents.json").read_text())
                self.assertTrue((imageset / info["images"][0]["filename"]).is_file())


if __name__ == "__main__":
    unittest.main()
