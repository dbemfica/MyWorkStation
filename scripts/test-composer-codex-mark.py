"""Verifica a ligação da variante branca do Codex ao botão do compositor."""
import re
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parents[1]


class ComposerCodexMarkTest(unittest.TestCase):
    def test_model_trigger_uses_desktop_mark_for_codex(self):
        composer = (ROOT / "App/Features/Composer/ComposerView.swift").read_text()
        trigger = composer.split("struct ModelTrigger: View", 1)[1]
        self.assertRegex(
            trigger,
            re.compile(
                r'ModelProviderIcon\(\s*asset: asset,\s*'
                r'usesDesktopMark: session\.selection\.providerID == ConnectorID\("codex"\)\s*\)',
            ),
        )


if __name__ == "__main__":
    unittest.main()
