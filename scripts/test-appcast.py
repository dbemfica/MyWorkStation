"""Verifica o appcast com um app sintético e chaves geradas na hora. Rode depois de compilar: usa a ferramenta do Sparkle fixado."""
import base64
import os
from pathlib import Path
import plistlib
import re
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/generate-appcast.sh"
PUBLIC = ('import CryptoKit; import Foundation; '
          'let d = Data(base64Encoded: readLine()!)!; '
          'print(try! Curve25519.Signing.PrivateKey(rawRepresentation: d).publicKey.rawRepresentation.base64EncodedString())')


def new_key(folder):
    private = base64.b64encode(os.urandom(32)).decode()
    source = Path(folder) / "chave.swift"
    source.write_text(PUBLIC)
    result = subprocess.run(["xcrun", "swift", source], input=private + "\n", capture_output=True, text=True, check=True)
    return private, result.stdout.strip()


class AppcastTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.folder = tempfile.TemporaryDirectory()
        cls.addClassCleanup(cls.folder.cleanup)
        cls.root = Path(cls.folder.name)
        cls.private, cls.public = new_key(cls.root)
        cls.other, _ = new_key(cls.root)
        cls.dist = cls.root / "dist"
        cls.package(cls.public, cls.dist)

    @classmethod
    def package(cls, public, dist):
        app = cls.root / "conteudo/Exemplo.app"
        exe = app / "Contents/MacOS/Exemplo"
        exe.parent.mkdir(parents=True, exist_ok=True)
        with (app / "Contents/Info.plist").open("wb") as file:
            plistlib.dump({"CFBundleExecutable": "Exemplo", "CFBundleIdentifier": "test.exemplo", "CFBundleName": "Exemplo",
                           "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "9.8.7", "CFBundleVersion": "987",
                           "LSMinimumSystemVersion": "26.0", "SUFeedURL": "https://exemplo.test/appcast.xml",
                           "SUPublicEDKey": public, "SURequireSignedFeed": True, "SUVerifyUpdateBeforeExtraction": True}, file)
        source = cls.root / "main.c"
        source.write_text("int main(void) { return 0; }\n")
        subprocess.run(["xcrun", "clang", "-o", exe, source], check=True, capture_output=True)
        subprocess.run(["codesign", "--force", "--sign", "-", app], check=True, capture_output=True)
        dist.mkdir(exist_ok=True)
        subprocess.run(["hdiutil", "create", "-quiet", "-ov", "-srcfolder", app.parent, "-format", "UDZO",
                        dist / "MyWorkstation-9.8.7.dmg"], check=True, capture_output=True)

    def setUp(self):
        self.feed = self.dist / "appcast.xml"
        self.feed.unlink(missing_ok=True)

    def generate(self, key, dist=None):
        return subprocess.run([SCRIPT, dist or self.dist], input=key, capture_output=True, text=True)

    def test_signed_feed_points_to_the_release(self):
        result = self.generate(self.private)
        self.assertEqual(result.returncode, 0, "o appcast deveria ser gerado")
        feed = self.feed.read_text()
        self.assertIn("https://github.com/dbemfica/MyWorkStation/releases/download/v9.8.7/MyWorkstation-9.8.7.dmg", feed)
        self.assertIn("<sparkle:version>987</sparkle:version>", feed)
        self.assertRegex(feed, r'sparkle:edSignature="[^"]+"')
        self.assertFalse(self.private in feed + result.stdout + result.stderr, "a chave privada vazou")
        self.assertEqual(sorted(p.name for p in self.dist.iterdir()), ["MyWorkstation-9.8.7.dmg", "appcast.xml"])

    def test_refuses_missing_or_wrong_key(self):
        for name, key in (("ausente", ""), ("outra", self.other), ("inválida", "chave-ficticia")):
            with self.subTest(name=name):
                result = self.generate(key)
                self.assertNotEqual(result.returncode, 0)
                self.assertFalse(self.feed.exists())
                self.assertFalse(bool(key) and key in result.stdout + result.stderr, "a chave vazou")

    def test_refuses_app_without_public_key(self):
        dist = self.root / "sem-chave"
        self.package("", dist)
        self.assertNotEqual(self.generate(self.private, dist).returncode, 0)
        self.assertFalse((dist / "appcast.xml").exists())

    def test_verification_catches_tampering(self):
        self.assertEqual(self.generate(self.private).returncode, 0)
        image = self.dist / "MyWorkstation-9.8.7.dmg"
        def verify(feed, file):
            return subprocess.run(["xcrun", "swift", ROOT / "scripts/verify-appcast.swift", feed, file, self.public],
                                  capture_output=True).returncode
        self.assertEqual(verify(self.feed, image), 0)
        bad_image = self.root / "adulterada.dmg"
        data = bytearray(image.read_bytes())
        data[len(data) // 2] ^= 1
        bad_image.write_bytes(data)
        self.assertNotEqual(verify(self.feed, bad_image), 0)
        bad_feed = self.root / "adulterado.xml"
        bad_feed.write_text(re.sub("987</sparkle:version>", "988</sparkle:version>", self.feed.read_text()))
        self.assertNotEqual(verify(bad_feed, image), 0)


if __name__ == "__main__":
    unittest.main()
