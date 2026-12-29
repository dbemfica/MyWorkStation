"""Verifica scripts/release.sh num repositório temporário. GitHub, Keychain e compilação são dublês, sem rede."""
import base64
from concurrent.futures import ThreadPoolExecutor
import json
import os
from pathlib import Path
import plistlib
import shutil
import subprocess
import sys
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[1]
FILES = ["MyWorkstation-{}.dmg", "MyWorkstation-{}.dmg.sha256", "appcast.xml"]

# Um dublê para todos os comandos externos. Registra cada chamada e guarda o estado do GitHub num JSON.
FAKE = r'''
import json, os, plistlib, re, subprocess, sys
from pathlib import Path
name, args = Path(sys.argv[0]).name, sys.argv[1:]
base = Path(os.environ["FAKE_ROOT"])
with (base / "chamadas").open("a") as log:
    log.write(json.dumps([name, *args]) + "\n")
state = json.loads((base / "estado").read_text())
def save(): (base / "estado").write_text(json.dumps(state))
def option(key): return args[args.index(key) + 1] if key in args else None
def answer(value):
    if option("--jq"):
        subprocess.run(["jq", "-r", option("--jq")], input=json.dumps(value), text=True, check=True)
    else:
        print(json.dumps(value))
if name == "xcodegen":
    text = Path("project.yml").read_text()
    info = {k: re.search(rf'{k}: "(.+)"', text)[1] for k in ("CFBundleShortVersionString", "CFBundleVersion")}
    Path("App/Resources/Info.plist").write_bytes(plistlib.dumps(info))
elif name == "security":
    if not state["chave"]: sys.exit(44)
    if "-w" in args: print((base / "keychain").read_text())
elif name == "gh":
    command = " ".join(args[:2])
    releases, runs = state["releases"], state["runs"]
    if command == "auth status": pass
    elif command == "secret list": answer([{"name": n} for n in state["secrets"]])
    elif command == "repo view": answer({"url": "https://exemplo.test/app"})
    elif command == "run list": answer([r for r in runs if r["branch"] == option("--branch")])
    elif command == "run watch":
        run = next(r for r in runs if r["databaseId"] == int(args[2]))
        run["status"] = "completed"
        version = run["branch"][1:]
        releases[run["branch"]] = {"draft": True, "body": "Aviso do fluxo.\n\n## What's Changed\n* x",
            "assets": [f"MyWorkstation-{version}.dmg", f"MyWorkstation-{version}.dmg.sha256", "appcast.xml"]}
        save()
    elif command == "workflow run":
        runs.insert(0, {"databaseId": 900, "status": "queued", "branch": option("--ref")}); save()
    elif command == "release list":
        if state["fora_do_ar"]: sys.exit(1)
        answer([{"tagName": t, "isDraft": r["draft"]} for t, r in releases.items()])
    elif command == "release view":
        r = releases[args[2]]
        answer({"body": r["body"], "isDraft": r["draft"], "assets": [{"name": a, "state": "uploaded"} for a in r["assets"]]})
    elif command == "release create":
        files = [Path(a).name for a in args[3:] if Path(a).is_file()]
        releases[args[2]] = {"draft": "--draft" in args, "body": option("--notes"), "assets": files}; save()
    elif command == "release delete-asset": releases[args[2]]["assets"].remove(args[3]); save()
    elif command == "release upload":
        releases[args[2]]["assets"] += [Path(a).name for a in args[3:]]; save()
    elif command == "release edit":
        if "--notes-file" in args: releases[args[2]]["body"] = sys.stdin.read()
        if "--draft=false" in args: releases[args[2]]["draft"] = False
        save()
    else: sys.exit("chamada inesperada: " + command)
'''

BUILD = r'''#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
echo "compilar $(git rev-parse HEAD) $PWD" >> "$FAKE_ROOT/etapas"
mkdir -p build
echo "log ficticio" > build/release.log
[[ -z "${FALHA_BUILD:-}" ]]
'''
PACKAGE = r'''#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
echo empacotar >> "$FAKE_ROOT/etapas"
mkdir -p build/dist
cd build/dist
file="MyWorkstation-$(plutil -extract CFBundleShortVersionString raw ../../App/Resources/Info.plist).dmg"
echo imagem > "$file"
shasum -a 256 "$file" > "$file.sha256"
if [[ -n "${ANEXO_EXTRA:-}" ]]; then echo x > extra.txt; fi
'''
APPCAST = r'''#!/bin/bash
set -euo pipefail
IFS= read -r key
[[ "$key" == "$(cat "$FAKE_ROOT/keychain")" ]]
echo appcast >> "$FAKE_ROOT/etapas"
echo feed > "$(dirname "$0")/../build/dist/appcast.xml"
'''


class ReleaseTests(unittest.TestCase):
    def setUp(self):
        folder = tempfile.TemporaryDirectory()
        self.addCleanup(folder.cleanup)
        self.root = Path(folder.name).resolve()
        self.key = base64.b64encode(os.urandom(32)).decode()
        (self.root / "keychain").write_text(self.key)
        (self.root / "etapas").touch()
        (self.root / "chamadas").touch()
        self.state(releases={}, runs=[], secrets=["SPARKLE_PRIVATE_KEY"], chave=True, fora_do_ar=False)
        commands = self.root / "comandos"
        commands.mkdir()
        for name in ("gh", "security", "xcodegen", "gitleaks", "sleep"):
            path = commands / name
            path.write_text(f"#!{sys.executable}\n{FAKE}")
            path.chmod(0o755)
        self.env = {"PATH": f"{commands}:/usr/bin:/bin", "HOME": str(self.root), "TMPDIR": str(self.root),
                    "FAKE_ROOT": str(self.root), "GIT_CONFIG_GLOBAL": "/dev/null", "GIT_CONFIG_NOSYSTEM": "1",
                    "GIT_AUTHOR_NAME": "Pessoa", "GIT_AUTHOR_EMAIL": "pessoa@exemplo.test",
                    "GIT_COMMITTER_NAME": "Pessoa", "GIT_COMMITTER_EMAIL": "pessoa@exemplo.test"}
        if "DEVELOPER_DIR" in os.environ:
            self.env["DEVELOPER_DIR"] = os.environ["DEVELOPER_DIR"]

        self.repo = self.root / "projeto"
        (self.repo / "scripts/hooks").mkdir(parents=True)
        (self.repo / "scripts/hooks/LEIAME").touch()
        (self.repo / "App/Resources").mkdir(parents=True)
        shutil.copy(ROOT / "scripts/release.sh", self.repo / "scripts/release.sh")
        for name, text in (("build-release", BUILD), ("package-dmg", PACKAGE), ("generate-appcast", APPCAST)):
            path = self.repo / f"scripts/{name}.sh"
            path.write_text(text)
            path.chmod(0o755)
        (self.repo / ".gitignore").write_text("build/\n.worktrees\n")
        self.version("1.0.0", "1")
        subprocess.run(["git", "init", "-q", "--bare", self.root / "origem.git"], env=self.env, check=True)
        self.git("init", "-q", "-b", "main")
        self.git("config", "core.hooksPath", "scripts/hooks")
        self.git("remote", "add", "origin", self.root / "origem.git")
        self.commit_tag("v1.0.0")
        self.git("push", "-q", "origin", "main", "v1.0.0")

    def state(self, **changes):
        path = self.root / "estado"
        value = json.loads(path.read_text()) if path.exists() else {}
        value.update(changes)
        path.write_text(json.dumps(value))
        return value

    def version(self, number, build):
        (self.repo / "project.yml").write_text(
            f'info:\n  CFBundleShortVersionString: "{number}"\n  CFBundleVersion: "{build}"\n  SUPublicEDKey: "ficticia"\n')
        (self.repo / "App/Resources/Info.plist").write_bytes(
            plistlib.dumps({"CFBundleShortVersionString": number, "CFBundleVersion": build}))

    def git(self, *args):
        return subprocess.run(["git", *args], cwd=self.repo, env=self.env, check=True, capture_output=True, text=True).stdout.strip()

    def commit_tag(self, tag):
        self.git("add", ".")
        self.git("commit", "-q", "--allow-empty", "-m", "feat: exemplo")
        self.git("tag", "-a", tag, "--cleanup=verbatim", "-m", f"My Workstation {tag}\n\n## Novidades\n\n* exemplo")

    def pushed(self, tag):
        self.git("push", "-q", "origin", "main", tag)

    def run_script(self, *args, answers="", **env):
        result = subprocess.run(["scripts/release.sh", *args], cwd=self.repo, env={**self.env, **env},
                                input=answers, capture_output=True, text=True)
        self.output = result.stdout + result.stderr
        return result.returncode

    def new_version(self, *args, publish="n", **env):
        self.git("commit", "-q", "--allow-empty", "-m", "feat: novidade")
        return self.run_script(*args, answers=f"\nn\ns\n{publish}\n", **env)

    def steps(self):
        return [line.split()[0] for line in (self.root / "etapas").read_text().splitlines()]

    def calls(self, *prefix):
        calls = [json.loads(line) for line in (self.root / "chamadas").read_text().splitlines()]
        return [call for call in calls if call[:len(prefix)] == list(prefix)]

    def remote_tags(self):
        return self.git("ls-remote", "--tags", "--refs", "origin").split("refs/tags/")[1:]

    def assert_clean(self):
        self.assertEqual(len(self.git("worktree", "list").splitlines()), 1)
        folder = self.repo / ".worktrees"
        self.assertEqual(list(folder.iterdir()) if folder.exists() else [], [])

    def assets(self, version="1.0.0"):
        return sorted(name.format(version) for name in FILES)

    def test_new_version_is_built_here_from_the_tagged_commit(self):
        self.assertEqual(self.new_version(), 0, self.output)
        self.assertEqual(self.steps(), ["compilar", "empacotar", "appcast"])
        built, folder = (self.root / "etapas").read_text().splitlines()[0].split()[1:]
        self.assertEqual(built, self.git("rev-parse", "v1.0.1^{commit}"))
        self.assertNotEqual(Path(folder), self.repo)
        release = self.state()["releases"]["v1.0.1"]
        self.assertTrue(release["draft"])
        self.assertEqual(sorted(release["assets"]), self.assets("1.0.1"))
        self.assertIn("Requer macOS 26", release["body"])
        self.assertIn("não é notarizada", release["body"])
        self.assertIn("* feat: novidade", release["body"])
        self.assertIn("--verify-tag", self.calls("gh", "release", "create")[0])
        self.assertEqual(self.calls("gh", "workflow", "run"), [])
        self.assertEqual(sorted(p.name for p in (self.repo / "build/dist/v1.0.1").iterdir()), self.assets("1.0.1"))
        self.assert_clean()

    def test_publishes_only_after_confirmation(self):
        self.assertEqual(self.new_version(publish="s"), 0, self.output)
        self.assertFalse(self.state()["releases"]["v1.0.1"]["draft"])

    def test_publish_defaults_to_yes(self):
        self.assertEqual(self.new_version(publish=""), 0, self.output)
        self.assertFalse(self.state()["releases"]["v1.0.1"]["draft"])

    def test_every_question_shows_its_default(self):
        self.assertEqual(self.new_version(publish="n"), 0, self.output)
        self.assertIn("Versão [1.0.1]:", self.output)
        self.assertIn("Editar a descrição? [s/N]", self.output)
        self.assertIn("Criar o commit e a tag v1.0.1", self.output)
        self.assertIn("[S/n]", self.output)

    def test_nothing_is_sent_when_the_build_fails(self):
        self.git("commit", "-q", "--allow-empty", "-m", "feat: novidade")
        before = self.git("rev-parse", "HEAD")
        self.assertNotEqual(self.run_script(answers="\nn\ns\n", FALHA_BUILD="1"), 0)
        self.assertEqual(self.steps(), ["compilar"])
        self.assertEqual(self.git("rev-parse", "HEAD"), before)
        self.assertEqual(self.git("status", "--porcelain"), "")
        self.assertEqual(self.git("tag"), "v1.0.0")
        self.assertEqual([t.strip().split()[0] for t in self.remote_tags()], ["v1.0.0"])
        self.assertEqual(self.state()["releases"], {})
        self.assertEqual((self.repo / "build/release-v1.0.1.log").read_text(), "log ficticio\n")
        self.assert_clean()

    def test_finish_builds_a_tag_without_release(self):
        self.assertEqual(self.run_script("--finish", "v1.0.0", answers="n\n"), 0, self.output)
        self.assertEqual(sorted(self.state()["releases"]["v1.0.0"]["assets"]), self.assets())
        self.assert_clean()

    def test_finish_uses_a_complete_draft(self):
        self.state(releases={"v1.0.0": {"draft": True, "body": "Aviso.\n\n## What's Changed\n* x", "assets": self.assets()}})
        self.assertEqual(self.run_script("--finish", "v1.0.0", answers="s\n"), 0, self.output)
        self.assertEqual(self.steps(), [])
        release = self.state()["releases"]["v1.0.0"]
        self.assertEqual(release["body"], "Aviso.\n\n## Novidades\n\n* exemplo\n")
        self.assertFalse(release["draft"])

    def test_finish_rebuilds_every_file_of_a_partial_draft(self):
        # O DMG muda a cada geração: misturar arquivos de duas gerações quebraria o SHA-256 e o appcast.
        self.state(releases={"v1.0.0": {"draft": True, "body": "", "assets": self.assets()[:1]}})
        self.assertEqual(self.run_script("--finish", "v1.0.0", answers="n\n"), 0, self.output)
        self.assertEqual(len(self.calls("gh", "release", "delete-asset")), 1)
        self.assertEqual(self.calls("gh", "release", "create"), [])
        release = self.state()["releases"]["v1.0.0"]
        self.assertEqual(sorted(release["assets"]), self.assets())
        self.assertIn("não é notarizada", release["body"])

    def test_finish_refuses_a_published_release(self):
        self.state(releases={"v1.0.0": {"draft": False, "body": "", "assets": self.assets()}})
        self.assertNotEqual(self.run_script("--finish", "v1.0.0"), 0)
        self.assertIn("já está publicada", self.output)
        self.assertEqual(self.steps(), [])
        self.assertEqual(self.calls("gh", "release", "edit"), [])

    def test_finish_stops_when_github_does_not_answer(self):
        self.state(fora_do_ar=True)
        self.assertNotEqual(self.run_script("--finish", "v1.0.0"), 0)
        self.assertEqual(self.steps(), [])

    def test_finish_refuses_a_tag_that_differs_from_origin(self):
        self.commit_tag("v1.0.1")
        self.assertNotEqual(self.run_script("--finish", "v1.0.1"), 0)
        self.assertIn("origin", self.output)
        self.git("tag", "-d", "v1.0.0")
        self.commit_tag("v1.0.0")
        self.assertNotEqual(self.run_script("--finish", "v1.0.0"), 0)
        self.assertIn("origin", self.output)
        self.assertEqual(self.steps(), [])

    def test_refuses_a_version_that_differs_from_the_tag(self):
        self.commit_tag("v2.0.0")
        self.pushed("v2.0.0")
        self.assertNotEqual(self.run_script("--finish", "v2.0.0"), 0)
        self.assertIn("não corresponde", self.output)
        self.assertEqual(self.steps(), [])
        self.assert_clean()

    def test_refuses_unexpected_files(self):
        self.assertNotEqual(self.run_script("--finish", "v1.0.0", ANEXO_EXTRA="1"), 0)
        self.assertEqual(self.state()["releases"], {})
        self.assert_clean()

    def test_requires_the_update_key_before_building(self):
        self.state(chave=False)
        self.assertNotEqual(self.run_script("--finish", "v1.0.0"), 0)
        self.assertNotEqual(self.new_version(), 0)
        self.assertEqual(self.steps(), [])
        self.assertEqual(self.git("tag"), "v1.0.0")

    def test_update_key_never_leaves_the_pipe(self):
        self.assertEqual(self.new_version(), 0, self.output)
        self.assertFalse(self.key in self.output, "a chave apareceu na saída")
        self.assertFalse(self.key in (self.root / "chamadas").read_text(), "a chave apareceu em argumentos")
        for path in self.root.rglob("*"):
            if path.is_file() and path != self.root / "keychain":
                self.assertFalse(self.key.encode() in path.read_bytes(), "a chave foi gravada em arquivo")

    def test_actions_waits_for_the_new_run(self):
        self.state(chave=False, runs=[{"databaseId": 5, "status": "completed", "branch": "v1.0.0"}])
        self.assertEqual(self.run_script("--actions", "--finish", "v1.0.0", answers="n\n"), 0, self.output)
        self.assertEqual([call[3] for call in self.calls("gh", "run", "watch")], ["900"])
        self.assertEqual(self.steps(), [])
        self.assertIn("Aviso do fluxo.", self.state()["releases"]["v1.0.0"]["body"])

    def test_actions_resumes_a_run_in_progress(self):
        self.state(runs=[{"databaseId": 7, "status": "queued", "branch": "v1.0.0"}])
        self.assertEqual(self.run_script("--actions", "--finish", "v1.0.0", answers="n\n"), 0, self.output)
        self.assertEqual(self.calls("gh", "workflow", "run"), [])
        self.assertEqual([call[3] for call in self.calls("gh", "run", "watch")], ["7"])

    def test_local_build_refuses_a_run_in_progress(self):
        # Os dois criariam um rascunho da mesma versão.
        self.state(runs=[{"databaseId": 7, "status": "queued", "branch": "v1.0.0"}])
        self.assertNotEqual(self.run_script("--finish", "v1.0.0"), 0)
        self.assertIn("gh run cancel 7", self.output)
        self.assertEqual(self.steps(), [])

    def test_actions_builds_a_new_version_after_the_push(self):
        self.assertEqual(self.new_version("--actions"), 0, self.output)
        self.assertEqual(self.steps(), [])
        self.assertEqual(self.calls("gh", "workflow", "run"), [["gh", "workflow", "run", "release.yml", "--ref", "v1.0.1"]])

    def test_dry_run_changes_nothing(self):
        self.git("commit", "-q", "--allow-empty", "-m", "feat: novidade")
        self.assertEqual(self.run_script("--dry-run"), 0, self.output)
        self.assertEqual(self.steps(), [])
        self.assertEqual(self.git("tag"), "v1.0.0")


def run_together(suite):
    """Cada teste tem a própria pasta e só espera subprocessos: quatro por vez cortam o tempo sem disputar o Mac."""
    def run(test):
        result = unittest.TestResult()
        test.run(result)
        return result
    with ThreadPoolExecutor(max_workers=4) as pool:
        results = list(pool.map(run, suite))
    problems = [item for result in results for item in result.failures + result.errors]
    for test, trace in problems:
        print(f"FAIL: {test}\n{trace}", file=sys.stderr)
    count = sum(result.testsRun for result in results)
    print(f"Ran {count} tests: {'FAILED' if problems or not count else 'OK'}", file=sys.stderr)
    return 1 if problems or not count else 0


if __name__ == "__main__":
    # Com argumentos, vale o executor padrão, como em: test-release.py ReleaseTests.test_dry_run_changes_nothing
    if len(sys.argv) > 1:
        unittest.main()
    sys.exit(run_together(unittest.defaultTestLoader.loadTestsFromTestCase(ReleaseTests)))
