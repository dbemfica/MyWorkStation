"""Verifica o empacotamento do DMG com um aplicativo mínimo e sintético, sem credenciais nem rede."""
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
SCRIPT = ROOT / "scripts/package-dmg.sh"


class PackageDMGTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name)
        self.out = self.root / "saida"
        self.app = self.root / "Exemplo.app"
        self.exe = self.app / "Contents/MacOS/Exemplo"
        self.exe.parent.mkdir(parents=True)
        with (self.app / "Contents/Info.plist").open("wb") as file:
            plistlib.dump({"CFBundleExecutable": "Exemplo", "CFBundleIdentifier": "test.exemplo",
                           "CFBundlePackageType": "APPL", "CFBundleShortVersionString": "9.8.7"}, file)
        source = self.root / "main.c"
        source.write_text("int main(void) { return 0; }\n")
        subprocess.run(["xcrun", "clang", "-o", self.exe, source], check=True, capture_output=True)

    def package(self, **extra):
        env = {"PATH": os.environ["PATH"], "HOME": str(self.root), "TMPDIR": str(self.root), **extra}
        if "DEVELOPER_DIR" in os.environ:
            env["DEVELOPER_DIR"] = os.environ["DEVELOPER_DIR"]
        return subprocess.run([SCRIPT, self.app, self.out], env=env, capture_output=True, text=True)

    def test_creates_verified_image_and_checksum(self):
        result = self.package()
        self.assertEqual(result.returncode, 0, result.stderr)
        image = self.out / "MyWorkstation-9.8.7.dmg"
        self.assertTrue(image.is_file())
        subprocess.run(["shasum", "-a", "256", "-c", image.name + ".sha256"], cwd=self.out, check=True, capture_output=True)
        mount = self.root / "volume"
        mount.mkdir()
        subprocess.run(["hdiutil", "attach", image, "-nobrowse", "-readonly", "-mountpoint", mount],
                       check=True, capture_output=True)
        try:
            self.assertEqual(os.readlink(mount / "Applications"), "/Applications")
            signature = subprocess.run(["codesign", "-dvv", mount / "Exemplo.app"], capture_output=True, text=True).stderr
            self.assertIn("Signature=adhoc", signature)
        finally:
            subprocess.run(["hdiutil", "detach", mount], check=True, capture_output=True)

    def test_signs_nested_updater_components(self):
        framework = self.app / "Contents/Frameworks/Sparkle.framework"
        version = framework / "Versions/B"
        (version / "Resources").mkdir(parents=True)
        for link, target in (("Versions/Current", "B"), ("Sparkle", "Versions/Current/Sparkle"),
                             ("Resources", "Versions/Current/Resources")):
            (framework / link).symlink_to(target)
        info = {"CFBundleExecutable": "Sparkle", "CFBundleIdentifier": "test.sparkle", "CFBundlePackageType": "FMWK"}
        (version / "Resources/Info.plist").write_bytes(plistlib.dumps(info))
        shutil.copy(self.exe, version / "Sparkle")
        shutil.copy(self.exe, version / "Autoupdate")
        nested = {"Autoupdate": version / "Autoupdate"}
        for name in ("XPCServices/Installer.xpc", "XPCServices/Downloader.xpc", "Updater.app"):
            bundle = version / name
            (bundle / "Contents/MacOS").mkdir(parents=True)
            shutil.copy(self.exe, bundle / "Contents/MacOS/Exemplo")
            (bundle / "Contents/Info.plist").write_bytes(plistlib.dumps(
                {"CFBundleExecutable": "Exemplo", "CFBundleIdentifier": "test." + bundle.stem.lower(),
                 "CFBundlePackageType": "APPL" if name.endswith("app") else "XPC!"}))
            nested[name] = bundle
        for path in nested.values():
            subprocess.run(["codesign", "--remove-signature", path], check=True, capture_output=True)
        result = self.package()
        self.assertEqual(result.returncode, 0, result.stderr)
        mount = self.root / "volume"
        mount.mkdir()
        subprocess.run(["hdiutil", "attach", self.out / "MyWorkstation-9.8.7.dmg", "-nobrowse", "-readonly", "-mountpoint", mount],
                       check=True, capture_output=True)
        try:
            for name in nested:
                with self.subTest(name=name):
                    path = mount / "Exemplo.app/Contents/Frameworks/Sparkle.framework/Versions/B" / name
                    self.assertEqual(subprocess.run(["codesign", "--verify", "--strict", path], capture_output=True).returncode, 0)
        finally:
            subprocess.run(["hdiutil", "detach", mount], check=True, capture_output=True)

    def test_refuses_local_paths(self):
        (self.app / "Contents/Resources").mkdir()
        (self.app / "Contents/Resources/nota.txt").write_text("/Users/teste/src")
        self.assertNotEqual(self.package().returncode, 0)
        self.assertEqual(list(self.out.glob("*.dmg")), [])

    def test_refuses_partial_signing_configuration(self):
        for extra in [{"SIGN_IDENTITY": "Developer ID Application"}, {"NOTARY_KEY_ID": "FICTICIO"}]:
            with self.subTest(extra=extra):
                result = self.package(**extra)
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("SIGN_IDENTITY", result.stderr)
                self.assertEqual(list(self.out.glob("*.dmg")), [])


if __name__ == "__main__":
    unittest.main()
