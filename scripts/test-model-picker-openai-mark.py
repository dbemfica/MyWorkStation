"""Verifica o ícone dos modelos da OpenAI no seletor."""
import json
import unittest
import xml.etree.ElementTree as ET
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ModelPickerOpenAIMarkTest(unittest.TestCase):
    def test_openai_model_rows_use_chatgpt_mark(self):
        picker = (ROOT / "App/Features/ModelPicker/ModelPickerView.swift").read_text()
        self.assertIn("iconAsset: ModelProviderIcon.asset(for: entry)", picker)
        self.assertIn('case "OpenAI": "ChatGPTModelMark"', picker)
        self.assertIn("default: asset(for: model.providerID)", picker)
        self.assertIn("iconAsset: ModelProviderIcon.asset(for: descriptor.id)", picker)

    def test_chatgpt_mark_is_a_vector_asset(self):
        imageset = ROOT / "App/Resources/Assets.xcassets/ChatGPTModelMark.imageset"
        self.assertTrue((imageset / "Contents.json").is_file())
        manifest = json.loads((imageset / "Contents.json").read_text())
        self.assertTrue(manifest["properties"]["preserves-vector-representation"])
        artwork = ET.parse(imageset / manifest["images"][0]["filename"]).getroot()
        self.assertEqual(artwork.tag, "{http://www.w3.org/2000/svg}svg")
        self.assertEqual(
            [element.tag for element in artwork],
            ["{http://www.w3.org/2000/svg}path"],
        )
        self.assertEqual(artwork[0].get("fill"), "#FFFFFF")


if __name__ == "__main__":
    unittest.main()
