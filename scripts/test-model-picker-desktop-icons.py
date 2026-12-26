"""Verifica as marcas e cores usadas nas opções do seletor de modelos."""
import json
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ModelPickerDesktopIconsTest(unittest.TestCase):
    def test_picker_uses_desktop_variant(self):
        picker = (ROOT / "App/Features/ModelPicker/ModelPickerView.swift").read_text()
        self.assertIn("ModelProviderIcon(asset: iconAsset, usesDesktopMark: true)", picker)
        self.assertIn('case "AnthropicMark": "ClaudeDesktopMark"', picker)
        self.assertIn('case "GitHubMark": "CopilotDesktopMark"', picker)
        self.assertIn("Color(red: 217.0 / 255, green: 119.0 / 255, blue: 87.0 / 255)", picker)
        self.assertIn("asset == \"AnthropicMark\" ? claudeOrange : .white", picker)

    def test_claude_mark_is_always_desktop_orange(self):
        picker = (ROOT / "App/Features/ModelPicker/ModelPickerView.swift").read_text()
        self.assertIn('if asset == "AnthropicMark" { return "ClaudeDesktopMark" }', picker)
        self.assertIn("if usesDesktopMark || asset == \"AnthropicMark\" {", picker)

    def test_desktop_marks_are_in_asset_catalog(self):
        catalog = ROOT / "App/Resources/Assets.xcassets"
        for name in ("ClaudeDesktopMark", "CopilotDesktopMark"):
            with self.subTest(name=name):
                imageset = catalog / f"{name}.imageset"
                self.assertTrue((imageset / "Contents.json").is_file())
                manifest = json.loads((imageset / "Contents.json").read_text())
                self.assertTrue((imageset / manifest["images"][0]["filename"]).is_file())


if __name__ == "__main__":
    unittest.main()
