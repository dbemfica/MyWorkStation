"""Verificações locais com repositório descartável e credenciais sintéticas."""
import base64
import os
from pathlib import Path
import re
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]


class PublicationTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.env = {"PATH": os.environ["PATH"], "HOME": folder.name, "GIT_CONFIG_NOSYSTEM": "1"}

    def run_tool(self, *args):
        return subprocess.run(args, cwd=self.root, env=self.env, capture_output=True)

    def test_ignore(self):
        self.run_tool("git", "init", "-q")
        shutil.copy(ROOT / ".gitignore", self.root)
        for path in [".env", ".env.prod", "pasta/dev.env", "chave.p8", "login.p12",
                     "a.key", "a.pem", "a.keychain-db", "a.log", "state.json",
                     "state.backup-1.json", "dashboard.json", "token.local.xcconfig",
                     ".netrc", "secrets.json", "credentials.json", "app.dmg"]:
            with self.subTest(path=path):
                self.assertEqual(self.run_tool("git", "check-ignore", "-q", path).returncode, 0)
        for path in [".env.example", "Config/Signing.local.xcconfig.example", "App/code.swift"]:
            self.assertEqual(self.run_tool("git", "check-ignore", "-q", path).returncode, 1)

    def test_release(self):
        app = self.root / "Teste.app"
        exe = app / "Contents/MacOS/Teste"
        exe.parent.mkdir(parents=True)
        for content, status in [(b"binario", 0), (b"\0/Users/teste/src\0", 1),
                                (b"/private/var/folders/sintetico", 1),
                                (b"/home/teste/src", 1), (b"X"*76 + b"AZDOabcd", 1)]:
            with self.subTest(status=status, tamanho=len(content)):
                exe.write_bytes(content)
                result = self.run_tool(sys.executable, ROOT / "scripts/check-release.py", app)
                self.assertEqual(result.returncode, status)
                self.assertNotIn(content, result.stderr)
        exe.write_bytes(b"ok")
        (app / ".env").touch()
        self.assertEqual(self.run_tool(sys.executable, ROOT / "scripts/check-release.py", app).returncode, 1)

    def test_hook(self):
        self.run_tool("git", "init", "-q")
        hook = ROOT / "scripts/hooks/pre-commit"
        self.assertTrue(hook.is_file())
        shutil.copy(ROOT / ".gitleaks.toml", self.root)
        path = self.root / "exemplo.txt"
        path.write_text("conteúdo sintético")
        self.run_tool("git", "add", path)
        self.assertEqual(self.run_tool(hook).returncode, 0)
        token = "x1" * 38 + "AZDO" + "abcd"
        path.write_text(token)
        self.run_tool("git", "add", path)
        path.write_text("alteração fora do índice")
        result = self.run_tool(hook)
        self.assertEqual(result.returncode, 1)
        self.assertNotIn(token.encode(), result.stdout + result.stderr)

    def test_private_keys_and_url_passwords(self):
        # Montados em memória: o arquivo do teste não tem nada parecido com uma credencial.
        body = base64.b64encode(bytes((i * 73 + 41) % 256 for i in range(96))).decode()
        dashes, name = "-" * 5, "PRIVATE" + " KEY"
        key = f"{dashes}BEGIN {name}{dashes}\n{body}\n{dashes}END {name}{dashes}\n"
        password = "s1Nt3" + "t1c0" * 2
        cases = [("chave privada", key, 1),
                 ("senha em URL", "postgres://pessoa:" + password + "@banco.exemplo.test/app", 1),
                 ("senha codificada em URL", "postgres://pessoa:" + "s1%40" * 3 + "@banco.exemplo.test/app", 1),
                 ("URL sem usuário", "redis://:" + password + "@banco.exemplo.test/0", 1),
                 ("senha com arroba", "postgres://pessoa:" + "s1Nt@" + password + "@banco.exemplo.test/app", 1),
                 ("senha com dois-pontos", "postgres://pessoa:" + "s1Nt:" + password + "@banco.exemplo.test/app", 1),
                 ("chave com dígito no nome", key.replace(name, "X25519 " + name), 1),
                 ("URL só com usuário", "https://pessoa@exemplo.test/app", 0),
                 ("senha já oculta", "postgres://pessoa:[oculto]@banco.exemplo.test/app", 0),
                 ("URL sem senha", "https://exemplo.test:8443/pasta@2x", 0)]
        self.run_tool("git", "init", "-q")
        shutil.copy(ROOT / ".gitleaks.toml", self.root)
        app = self.root / "Teste.app"
        exe = app / "Contents/MacOS/Teste"
        exe.parent.mkdir(parents=True)
        text = self.root / "exemplo.txt"
        for label, content, status in cases:
            with self.subTest(formato=label, protecao="gitleaks"):
                text.write_text(content)
                self.run_tool("git", "add", text)
                result = self.run_tool(ROOT / "scripts/hooks/pre-commit")
                self.assertEqual(result.returncode, status)
                self.assertFalse(password.encode() in result.stdout + result.stderr, "o valor apareceu na saída")
            with self.subTest(formato=label, protecao="pacote"):
                exe.write_bytes(b"\0" + content.encode() + b"\0")
                result = self.run_tool(sys.executable, ROOT / "scripts/check-release.py", app)
                self.assertEqual(result.returncode, status)
                self.assertFalse(password.encode() in result.stdout + result.stderr, "o valor apareceu na saída")

    def test_only_the_public_update_key_is_allowed(self):
        # A chave pública das atualizações vai dentro do app. A exceção cobre só esse valor, só no project.yml.
        self.run_tool("git", "init", "-q")
        shutil.copy(ROOT / ".gitleaks.toml", self.root)
        project = (ROOT / "project.yml").read_text()
        public = re.search(r'^ +SUPublicEDKey: "([^"]+)"$', project, re.M)[1]
        other = base64.b64encode(bytes((i * 73 + 41) % 256 for i in range(32))).decode()
        cases = [("project.yml", project, 0),
                 ("project.yml", project.replace(public, other), 1),
                 ("project.yml", project + f'\napi_key: "{other}"\n', 1),
                 ("outro.yml", project, 1),
                 ("pasta/project.yml", project, 1)]
        for index, (name, content, status) in enumerate(cases):
            with self.subTest(caso=index):
                self.run_tool("git", "rm", "-rfq", "--cached", ".")
                path = self.root / name
                path.parent.mkdir(exist_ok=True)
                path.write_text(content)
                self.run_tool("git", "add", name)
                result = self.run_tool(ROOT / "scripts/hooks/pre-commit")
                self.assertEqual(result.returncode, status)
                self.assertFalse(other.encode() in result.stdout + result.stderr, "o valor apareceu na saída")


if __name__ == "__main__":
    unittest.main()
