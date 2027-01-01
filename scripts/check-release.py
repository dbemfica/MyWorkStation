"""Interrompe a distribuição se o pacote contiver dados locais ou credenciais."""
from pathlib import Path
import re
import sys

SENSITIVE = re.compile(
    rb"/Users/[^/\x00]+/|/home/[^/\x00]+/|/var/folders/|"
    rb"[A-Za-z0-9_-]{75,76}AZDO[A-Za-z0-9_-]{4,5}|"
    rb"-----BEGIN (?:[A-Z0-9]+ )*PRIVATE KEY-----|"
    rb"[A-Za-z][A-Za-z0-9+.-]{1,30}://[^\s\x00-\x1f/:@\"'<>(){}\\$\[\]]{0,64}:[^\s\x00-\x1f/\"'<>(){}\\$\[\]]{8,128}@[A-Za-z0-9]|"
    rb"gh[pousr]_[a-zA-Z0-9]{30,}|github_pat_[a-zA-Z0-9_]{60,}|sk-[a-zA-Z0-9_-]{32,}"
)


def validate(bundle):
    if not (bundle / "Contents/MacOS").is_dir():
        sys.exit("Pacote de aplicativo ausente ou inválido.")
    for path in bundle.rglob("*"):
        if path.is_symlink():
            if not path.resolve().is_relative_to(bundle.resolve()):
                sys.exit("Link externo ao pacote.")
            continue
        if not path.is_file():
            continue
        if (path.name.startswith((".env", "state.backup-"))
                or path.name in {"credentials.json", "secrets.json", "state.json", "dashboard.json"}
                or path.suffix in {".log", ".p8", ".p12", ".pem", ".key", ".env", ".xcconfig"}):
            sys.exit("Arquivo privado no pacote.")
        data = path.read_bytes()
        # O SDK pré-compilado da Microsoft inclui o caminho fixo do seu runner.
        if path.relative_to(bundle).as_posix() == "Contents/Frameworks/MSAL.framework/Versions/A/MSAL":
            data = data.replace(b"/Users/runner/work/1/s/MSAL/", b"")
        if SENSITIVE.search(data):
            sys.exit(f"Possível credencial ou caminho local em {path.relative_to(bundle)}.")


if __name__ == "__main__":
    validate(Path(sys.argv[1]))
