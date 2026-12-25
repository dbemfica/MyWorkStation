"""Confere que o hook barra arquivos privados mesmo com inclusão forçada."""
import os
from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class ProtectedFileTests(unittest.TestCase):
    def test_forced_private_file(self):
        with tempfile.TemporaryDirectory() as folder:
            env = {"PATH": os.environ["PATH"], "HOME": folder, "GIT_CONFIG_NOSYSTEM": "1"}

            def run(*args):
                return subprocess.run(args, env=env, cwd=folder, capture_output=True)

            run("git", "init", "-q")
            for name in [".gitignore", ".gitleaks.toml"]:
                shutil.copy(ROOT / name, folder)
            path = Path(folder) / ".env.local"
            path.write_text("ORGANIZACAO=exemplo")
            self.assertEqual(run("git", "add", "--force", path).returncode, 0)
            result = run(ROOT / "scripts/hooks/pre-commit")
            self.assertEqual(result.returncode, 1)
            self.assertNotIn(b"ORGANIZACAO", result.stderr)


if __name__ == "__main__":
    unittest.main()
