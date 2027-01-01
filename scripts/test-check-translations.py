#!/usr/bin/env python3
"""Confere que o verificador de textos acusa cada falha prevista e aceita o uso correto."""
import copy
import importlib.util
import json
from pathlib import Path
import tempfile
import unittest

spec = importlib.util.spec_from_file_location("check_translations", Path(__file__).with_name("check-translations.py"))
checker = importlib.util.module_from_spec(spec)
spec.loader.exec_module(checker)


def unit(value, state="translated"):
    return {"stringUnit": {"state": state, "value": value}}


def plural(**forms):
    return {"variations": {"plural": {form: unit(value) for form, value in forms.items()}}}


CATALOG = {
    "sample.title": {"localizations": {"pt-BR": unit("Olá, %1$(name)@"), "en": unit("Hello, %1$(name)@")}},
    "sample.files": {"localizations": {
        "pt-BR": plural(zero="%1$(count)lld arquivos", one="%1$(count)lld arquivo", other="%1$(count)lld arquivos"),
        "en": plural(one="%1$(count)lld file", other="%1$(count)lld files")}},
    "sample.notice": {"localizations": {"pt-BR": unit("Falha em %1$(place)@."), "en": unit("Failed in %1$(place)@.")}},
}
VIEW = 'Text(UIText(.sampleTitle(name: "x")))\nText(UIText(.sampleFiles(count: 2)))\nText(sample).interfaceSheet(isPresented: $open) {}\n'
NOTICE = 'let e = AppText("sample.notice", "Falha em \\(places["a"] ?? "b").", place)\n'


class TranslationTests(unittest.TestCase):
    def problems(self, view=VIEW, notice=NOTICE, change=lambda strings: None):
        strings = copy.deepcopy(CATALOG)
        change(strings)
        with tempfile.TemporaryDirectory() as folder:
            root = Path(folder)
            files = {
                "App/Resources/Localizable.xcstrings": json.dumps({"sourceLanguage": "pt-BR", "strings": strings}),
                "App/Features/Sample.swift": view,
                "Packages/WorkstationCore/Sources/Domain/Sample.swift": notice,
            }
            for name, text in files.items():
                (root / name).parent.mkdir(parents=True, exist_ok=True)
                (root / name).write_text(text)
            return checker.check(root)

    def assertReports(self, expected, **arguments):
        problems = self.problems(**arguments)
        self.assertEqual(len(problems), 1, problems)
        self.assertIn(expected, problems[0])

    def test_accepts_the_correct_use(self):
        self.assertEqual(self.problems(), [])

    def test_catalog_failures(self):
        def edit(key, language, value):
            return lambda strings: strings[key]["localizations"].__setitem__(language, value)

        self.assertReports("falta o texto", change=lambda s: s["sample.title"]["localizations"].pop("en"))
        self.assertReports("texto vazio", change=lambda s: s.__setitem__(
            "sample.empty", {"localizations": {"pt-BR": unit("Algo"), "en": unit(" ")}}))
        self.assertReports("tradução pendente", change=edit("sample.title", "en", unit("Hello, %1$(name)@", "needs_review")))
        self.assertReports("parâmetros diferentes", change=edit("sample.title", "en", unit("Hello")))
        self.assertReports("parâmetros diferentes", change=edit("sample.title", "en", unit("Hello, %1$(name)lld")))
        self.assertReports("% solto", change=lambda s: s.__setitem__(
            "sample.percent", {"localizations": {"pt-BR": unit("100% certo"), "en": unit("100%% right")}}))
        self.assertReports("forma de plural zero", change=edit("sample.files", "pt-BR", plural(one="%1$(count)lld arquivo", other="%1$(count)lld arquivos")))
        self.assertReports("forma de plural one", change=edit("sample.files", "en", plural(other="%1$(count)lld files")))

    def test_unused_and_missing_keys(self):
        self.assertReports("chave sem uso: sample.files", view=VIEW.replace(".sampleFiles(count: 2)", ".verbatim"))
        self.assertReports("chave ausente do catálogo: sample.other", notice=NOTICE + 'let o = AppText("sample.other", "Outro")\n')

    def test_portuguese_in_code_matches_the_catalog(self):
        self.assertReports("difere do catálogo", notice=NOTICE.replace("Falha em", "Erro em"))

    def test_arguments_match_the_catalog(self):
        two = lambda s: s.__setitem__("sample.two", {"localizations": {
            "pt-BR": unit("%1$(a)@ e %2$(b)@"), "en": unit("%1$(a)@ and %2$(b)@")}})
        self.assertReports("espera 1 parâmetro(s) e recebe 0", notice=NOTICE.replace(", place)", ")"))
        self.assertReports("espera 1 parâmetro(s) e recebe 2", notice=NOTICE.replace(", place)", ", place, 2)"))
        call = 'let t = AppText("sample.two", %s)\n'
        self.assertReports("espera 2 parâmetro(s) e recebe 1", change=two, notice=NOTICE + call % '"\\(a) e \\(b)", a')
        self.assertReports("espera 2 parâmetro(s) e recebe 1", change=two, notice=NOTICE + call % "title, a")
        for arguments in ['"\\(a) e \\(b)", f(a, b), "x, y)"', '"\\(a)" + " e \\(b)", [a, b], c.map { ($0, 1) }',
                          "title(a, b),\n    a,\n    b\n"]:
            with self.subTest(arguments):
                self.assertEqual(self.problems(change=two, notice=NOTICE + call % arguments), [])

    def test_literals_on_screen(self):
        for line in ['Text("Novo texto")', 'Button("Salvar") {}', 'x.help("Ajuda \\(name)")', 'x.accessibilityLabel(\n"Fechar")',
                     'view.setAccessibilityLabel("Editor")', 'model.showToast("Pronto")']:
            with self.subTest(line):
                self.assertReports("texto fora do catálogo", view=VIEW + line + "\n")

    def test_literals_that_are_not_text(self):
        for line in ['Text("·")', 'Text("\\(count)")', 'Text("\\(name(a: "texto de teste"))")', '// Text("Comentário")',
                     'Text("Marca") // sem-traducao: nome próprio', 'let id = "identificador interno"']:
            with self.subTest(line):
                self.assertEqual(self.problems(view=VIEW + line + "\n"), [])

    def test_presentations_that_lose_the_language(self):
        self.assertReports("use interfaceSheet", view=VIEW + "x.sheet(isPresented: $open) {}\n")
        self.assertReports("use interfacePopover", view=VIEW + "x.popover(item: $item) {}\n")

    def test_project(self):
        self.assertEqual(checker.check(Path(__file__).resolve().parents[1]), [])


if __name__ == "__main__":
    unittest.main()
