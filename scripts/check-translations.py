#!/usr/bin/env python3
"""Confere os textos da interface: catálogo completo nos dois idiomas e nenhum texto novo fora dele.

Uso: check-translations.py [raiz]. Veja docs/idioma-da-interface.md.
"""
import json
import re
import sys
from pathlib import Path

SOURCE, TRANSLATION = "pt-BR", "en"
# O português do Brasil usa `zero` em separado: sem a forma, 0 sairia no singular.
PLURALS = {SOURCE: {"zero", "one", "other"}, TRANSLATION: {"one", "other"}}
SPECIFIER = re.compile(r"%(?:(\d+)\$)?(?:\((\w+)\))?(lld|@)|%%|(%)")
# Onde um literal vira texto na tela.
VISIBLE = re.compile(
    r"\b(?:Text|Button|Label|Toggle|Picker|Menu|Section|TextField|SecureField|DisclosureGroup|ProgressView|Link|LabeledContent)\(\s*(?=\")"
    + r"|\.(?:help|navigationTitle|alert|confirmationDialog|accessibilityLabel|accessibilityValue|accessibilityHint)\(\s*(?=\")"
    + r"|\b(?:setAccessibilityLabel|setAccessibilityHelp|NSMenuItem\(title:|showToast)\(?\s*(?=\")"
)
# Folhas e popovers do SwiftUI voltam ao idioma do sistema.
RAW_PRESENTATION = re.compile(r"\.(sheet|popover)\((?:isPresented|item):")
LETTERS = re.compile(r"[A-Za-zÀ-ÿ]{2,}")
# Arquivos que simulam serviços: os textos deles são dados, não interface.
SIMULATED = re.compile(r"(^|/)(Simulated|TestSupport)")
OPT_OUT = "sem-traducao:"


def symbol(key):
    """O nome que o Xcode gera para a chave: `session.new` vira `sessionNew`."""
    parts = [p for p in re.split(r"[^A-Za-z0-9]+", key) if p]
    return parts[0][:1].lower() + parts[0][1:] + "".join(p[:1].upper() + p[1:] for p in parts[1:])


def parameters(text):
    """Parâmetros do texto, como {posição: (nome, tipo)}, ou o erro."""
    found, order = {}, 0
    for match in SPECIFIER.finditer(text):
        position, name, kind, bare = match.groups()
        if bare:
            return None, "tem um % solto (use %%)"
        if kind is None:
            continue
        order += 1
        found[int(position or order)] = (name, kind)
    return found, None


def values(localization):
    """Todos os textos de um idioma: {forma: unidade}, com "" para o que não tem plural."""
    if "stringUnit" in localization:
        return {"": localization["stringUnit"]}
    plural = localization.get("variations", {}).get("plural", {})
    return {form: item.get("stringUnit", {}) for form, item in plural.items()}


def check_catalog(name, catalog):
    problems = []
    for key, entry in catalog["strings"].items():
        signatures = {}
        for language in (SOURCE, TRANSLATION):
            where = f"{name}: {key} ({language})"
            texts = values(entry.get("localizations", {}).get(language, {}))
            if not texts:
                problems.append(f"{where}: falta o texto")
                continue
            if set(texts) != {""} and not PLURALS[language] <= set(texts):
                problems.append(f"{where}: falta a forma de plural {', '.join(sorted(PLURALS[language] - set(texts)))}")
            merged = {}
            for unit in texts.values():
                if not unit.get("value", "").strip():
                    problems.append(f"{where}: texto vazio")
                if unit.get("state") != "translated":
                    problems.append(f"{where}: tradução pendente")
                found, error = parameters(unit.get("value", ""))
                if error:
                    problems.append(f"{where}: {error}")
                merged.update(found or {})
            signatures[language] = merged
        if len(signatures) == 2:
            if signatures[SOURCE] != signatures[TRANSLATION]:
                problems.append(f"{name}: {key}: parâmetros diferentes entre os idiomas")
    return problems


def strip_comments(text):
    """Apaga comentários de linha sem mexer nas strings nem na contagem de linhas."""
    return re.sub(r'("(?:[^"\\\n]|\\.)*")|//[^\n]*', lambda m: m[1] or "", text)


def scan_literal(text, start):
    """Lê a string que começa em `start` (na aspa). Devolve (partes, fim); `None` marca cada interpolação."""
    parts, buffer, i = [], "", start + 1
    while i < len(text) and text[i] != '"':
        if text[i] == "\\" and text[i + 1] == "(":
            depth, i = 1, i + 2
            while depth:
                if text[i] == '"':
                    i = scan_literal(text, i)[1]
                    continue
                depth += {"(": 1, ")": -1}.get(text[i], 0)
                i += 1
            parts += [buffer, None]
            buffer = ""
        elif text[i] == "\\":
            buffer += {"n": "\n", "t": "\t"}.get(text[i + 1], text[i + 1])
            i += 2
        else:
            buffer += text[i]
            i += 1
    return parts + [buffer], i + 1


def count_arguments(text, position):
    """Quantos argumentos vão de `position` até fechar a chamada, sem contar vírgulas de strings e expressões internas."""
    depth, count, pending = 0, 0, False
    while position < len(text):
        character = text[position]
        if character == '"':
            position, pending = scan_literal(text, position)[1], True
            continue
        if character in ")]}":
            if depth == 0:
                break
            depth -= 1
        elif character in "([{":
            depth += 1
        if character == "," and depth == 0:
            count, pending = count + 1, False
        elif not character.isspace():
            pending = True
        position += 1
    return count + pending


def app_texts(text):
    """Cada `AppText("chave", fonte, ...)` do código: (posição, chave, partes do texto fonte ou None, parâmetros)."""
    for match in re.finditer(r'\bAppText\(\s*"([^"\\]*)"\s*,\s*', text):
        source, position = None, match.end()
        while text[position:position + 1] == '"':
            part, position = scan_literal(text, position)
            source = (source or []) + part
            joined = re.compile(r"\s*\+\s*").match(text, position)
            position = joined.end() if joined else position
        yield match.start(), match[1], source, count_arguments(text, match.end()) - 1


def same_text(source, value):
    """O texto do código e o do catálogo coincidem, com qualquer coisa no lugar das interpolações e dos parâmetros."""
    catalog, last = [], 0
    for match in SPECIFIER.finditer(value):
        catalog += [value[last:match.start()], "%" if match[0] == "%%" else None]
        last = match.end()
    catalog.append(value[last:])

    def fits(pattern, sample):
        expression = "".join("(.*?)" if part is None else re.escape(part) for part in pattern)
        return re.fullmatch(expression, "".join("\0" if part is None else part for part in sample), re.S)

    return bool(fits(catalog, source) or fits(source, catalog))


def check_code(root, strings):
    problems, used = [], set()
    symbols = {symbol(key): key for key in strings}
    app = sorted((root / "App").rglob("*.swift"))
    package = sorted((root / "Packages/WorkstationCore/Sources").rglob("*.swift"))
    for path in app + package:
        name = path.relative_to(root).as_posix()
        raw = path.read_text()
        text = strip_comments(raw)
        lines = raw.split("\n")

        def at(position):
            number = text.count("\n", 0, position) + 1
            return f"{name}:{number}", OPT_OUT in lines[number - 1]

        for position, key, source, received in app_texts(text):
            where, _ = at(position)
            if not key or SIMULATED.search(name):
                continue
            if key not in strings:
                problems.append(f"{where}: chave ausente do catálogo: {key}")
                continue
            used.add(key)
            expected = {position for localization in strings[key]["localizations"].values() for unit in values(localization).values()
                        for position in parameters(unit["value"])[0]}
            if received != len(expected):
                problems.append(f"{where}: {key} espera {len(expected)} parâmetro(s) e recebe {received}")
            if source is None:
                continue
            # O texto fonte do código é o que fica salvo e vai aos agentes: precisa ser o mesmo do catálogo.
            texts = values(strings[key]["localizations"][SOURCE])
            if "" in texts and not same_text(source, texts[""]["value"]):
                problems.append(f"{where}: o texto em português difere do catálogo: {key}")
        if path not in app:
            continue
        for match in re.finditer(r"\.([a-z]\w+)", text):
            if match[1] in symbols:
                used.add(symbols[match[1]])
        for match in VISIBLE.finditer(text):
            literal = "…".join(part for part in scan_literal(text, match.end())[0] if part)
            where, allowed = at(match.start())
            if LETTERS.search(literal) and not allowed:
                problems.append(f"{where}: texto fora do catálogo: “{literal}”")
        for match in RAW_PRESENTATION.finditer(text):
            where, _ = at(match.start())
            if name != "App/Localization/AppModel+Language.swift":
                problems.append(f"{where}: use interface{match[1].capitalize()} para manter o idioma escolhido")
    for key in sorted(set(strings) - used):
        problems.append(f"Localizable.xcstrings: chave sem uso: {key}")
    names = {}
    for key in strings:
        names.setdefault(symbol(key), []).append(key)
    problems += [f"Localizable.xcstrings: chaves com o mesmo símbolo: {', '.join(keys)}" for keys in names.values() if len(keys) > 1]
    return problems


def check(root):
    folder = root / "App/Resources"
    catalogs = {path.name: json.loads(path.read_text()) for path in sorted(folder.glob("*.xcstrings"))}
    problems = [problem for name, catalog in catalogs.items() for problem in check_catalog(name, catalog)]
    if "Localizable.xcstrings" not in catalogs:
        return problems + ["Localizable.xcstrings: catálogo ausente"]
    if problems:
        return problems
    return check_code(root, catalogs["Localizable.xcstrings"]["strings"])


def main():
    root = Path(sys.argv[1]) if len(sys.argv) > 1 else Path(__file__).resolve().parent.parent
    problems = check(root)
    for problem in problems:
        print(problem, file=sys.stderr)
    if problems:
        print(f"{len(problems)} problema(s) nos textos da interface. Veja docs/idioma-da-interface.md.", file=sys.stderr)
        return 1
    print("Textos da interface: catálogo completo nos dois idiomas.")
    return 0


if __name__ == "__main__":
    sys.exit(main())
