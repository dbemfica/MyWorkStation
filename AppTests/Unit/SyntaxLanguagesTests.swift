import Foundation
import Testing

/// Linguagens dos diffs e dos conflitos: o que cada uma tem de próprio.
@Suite("Realce de sintaxe: linguagens")
struct SyntaxLanguagesTests {
    private typealias Kind = SyntaxHighlighter.Kind

    /// Tipo do primeiro trecho com exatamente este texto; `nil` quando ele ficou sem cor.
    private func kind(of text: String, in code: String, _ language: String) -> Kind? {
        SyntaxHighlighter.tokens(code, language: language)?.first { $0.kind != .plain && $0.text == text }?.kind
    }

    static let samples: [(String, String, String, String, String)] = [
        ("go", "func a() { b := `x\\` // fim\n}", "func", "`x\\`", "// fim"),
        ("cs", "public class A { string b = \"oi\"; /* fim */ }", "class", "\"oi\"", "/* fim */"),
        ("java", "final String a = \"oi\"; // fim", "final", "\"oi\"", "// fim"),
        ("kt", "val a = \"\"\"x\ny\"\"\" // fim", "val", "\"\"\"x\ny\"\"\"", "// fim"),
        ("rs", "let a = \"oi\"; // fim", "let", "\"oi\"", "// fim"),
        ("sql", "Select 'oi' -- fim\nFROM t", "Select", "'oi'", "-- fim"),
        ("rb", "def a\n  \"oi\" # fim\nend", "def", "\"oi\"", "# fim"),
        ("php", "function a() { return 'oi'; } # fim", "function", "'oi'", "# fim"),
        ("c", "static char *a = \"oi\"; /* x\ny */", "static", "\"oi\"", "/* x\ny */"),
        ("cpp", "constexpr auto a = \"oi\"; // fim", "constexpr", "\"oi\"", "// fim"),
        ("m", "@interface A // fim\nchar *a = \"oi\";", "@interface", "\"oi\"", "// fim"),
        ("sh", "if true; then echo 'oi'; fi # fim", "then", "'oi'", "# fim"),
        ("dockerfile", "FROM a\nCMD [\"oi\"]\n# fim", "FROM", "\"oi\"", "# fim"),
        ("yaml", "a: true # fim\nb: \"oi\"", "true", "\"oi\"", "# fim"),
        ("toml", "a = true # fim\nb = \"oi\"", "true", "\"oi\"", "# fim"),
        ("html", "<a href=\"oi\"><!-- x\ny --></a>", "a", "\"oi\"", "<!-- x\ny -->"),
        ("scss", "@media a { b: \"oi\"; } // fim", "@media", "\"oi\"", "// fim"),
    ]

    @Test(arguments: samples)
    func highlightsEachLanguage(language: String, code: String, keyword: String, string: String, comment: String) {
        #expect(kind(of: keyword, in: code, language) == .keyword)
        #expect(kind(of: string, in: code, language) == .string)
        #expect(kind(of: comment, in: code, language) == .comment)
    }

    @Test(arguments: samples)
    func everyPrefixKeepsTheText(language: String, code: String, _: String, _: String, _: String) {
        let text = code + "\n<é k='🙂'>\\'\u{1F642}' \"a\\\"\" #x[ $y {z: 1; w = -2.5}\r\n</é"
        for end in text.indices {
            let prefix = String(text[..<end])
            #expect(SyntaxHighlighter.tokens(prefix, language: language)?.map(\.text).joined() == prefix)
        }
    }

    @Test func hashInsideAWordIsNotAShellComment() {
        let code = "echo $# ${a#b} x#y"
        #expect(SyntaxHighlighter.tokens(code, language: "sh")?.contains { $0.kind == .comment } == false)
        #expect(kind(of: "$HOME", in: "cd $HOME", "sh") == .property)
    }

    @Test func apostropheInsideTextDoesNotOpenAString() {
        #expect(SyntaxHighlighter.tokens("a: don't stop\nb: it's", language: "yaml")?.contains { $0.kind == .string } == false)
        let rust = "fn a<'a>(b: &'a str) { 'x'; '\\n' }"
        #expect(SyntaxHighlighter.tokens(rust, language: "rs")?.filter { $0.kind == .string }.map(\.text) == ["'x'", "'\\n'"])
    }

    @Test func keysAreSeparatedFromValues() {
        #expect(kind(of: "runs-on", in: "  runs-on: macos", "yaml") == .property)
        #expect(kind(of: "true", in: "true: a", "yaml") == .property)
        #expect(kind(of: "http", in: "url: http://a", "yaml") == nil)
        #expect(kind(of: "@v4", in: "uses: a/b@v4", "yaml") == nil)
        #expect(kind(of: "min-version", in: "min-version = 1", "toml") == .property)
        #expect(kind(of: "[tool.a]", in: "[tool.a]\nb = 1", "toml") == .type)
    }

    @Test func cssSeparatesPropertiesFromSelectors() {
        let code = "a:hover { font-size: 12px; color: #fff; background: url(http://x) }"
        #expect(kind(of: "a", in: code, "css") == nil)
        #expect(kind(of: "font-size", in: code, "css") == .property)
        #expect(kind(of: "12px", in: code, "css") == .number)
        #expect(kind(of: "#fff", in: code, "css") == .number)
        #expect(SyntaxHighlighter.tokens(code, language: "scss")?.contains { $0.kind == .comment } == false)
    }

    @Test func markupColorsOnlyTheTags() {
        let code = "<p class=\"a\">it's if</p><script>if (a<b) {}</script><i>"
        #expect(kind(of: "p", in: code, "html") == .keyword)
        #expect(kind(of: "class", in: code, "html") == .property)
        #expect(kind(of: "if", in: code, "html") == nil)
        #expect(kind(of: "b", in: code, "html") == nil)
        #expect(kind(of: "i", in: code, "html") == .keyword)
    }

    @Test func directivesAndRawStrings() {
        #expect(kind(of: "#include", in: "#include <a.h>", "c") == .keyword)
        #expect(kind(of: "@\"a\\\"", in: "var a = @\"a\\\";", "cs") == .string)
        #expect(kind(of: "r#\"a\"b\"#", in: "let a = r#\"a\"b\"#;", "rs") == .string)
        #expect(SyntaxHighlighter.tokens("#[Rota] class A {}", language: "php")?.contains { $0.kind == .comment } == false)
    }

    @Test(arguments: [
        ("a/Main.go", "go"), ("Dockerfile", "dockerfile"), ("x/Dockerfile.dev", "dockerfile"), (".zshrc", "sh"), (".env.local", "sh"),
        ("Gemfile", "rb"), ("Cargo.lock", "toml"), ("Package.resolved", "json"), ("A.SWIFT", "swift"), ("LICENSE", ""),
    ])
    func languageComesFromTheFileName(path: String, language: String) {
        #expect(SyntaxHighlighter.language(forPath: path) == language)
    }
}
