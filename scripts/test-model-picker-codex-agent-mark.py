"""Verifica a variante do ícone do Codex usada no seletor."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ModelPickerCodexAgentMarkTest(unittest.TestCase):
    def test_codex_uses_chatgpt_mark_in_picker(self):
        picker = (ROOT / "App/Features/ModelPicker/ModelPickerView.swift").read_text()
        self.assertRegex(
            picker,
            re.compile(
                r'guard usesDesktopMark else \{ return asset \}.*'
                r'case "OpenAIMark": "ChatGPTModelMark"',
                re.DOTALL,
            ),
        )


if __name__ == "__main__":
    unittest.main()
