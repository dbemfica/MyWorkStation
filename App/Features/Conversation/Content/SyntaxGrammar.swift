/// O que o realce precisa saber de cada linguagem.
struct SyntaxGrammar: Sendable {
    struct Quote: Sendable {
        let open: [UInt8], close: [UInt8]
        /// Continua depois da quebra de linha.
        let multiline: Bool
        /// A barra invertida protege o caractere seguinte.
        let escapes: Bool

        init(_ open: String, _ close: String? = nil, multiline: Bool = false, escapes: Bool = true) {
            self.open = Array(open.utf8)
            self.close = Array((close ?? open).utf8)
            self.multiline = multiline
            self.escapes = escapes
        }
    }

    struct LineComment: Sendable {
        let marker: [UInt8]
        /// Só vale no início ou depois de um espaço, como o `#` do shell.
        let needsSpace: Bool

        init(_ marker: String, needsSpace: Bool = false) {
            self.marker = Array(marker.utf8)
            self.needsSpace = needsSpace
        }
    }

    enum Apostrophe: Sendable {
        case string
        /// Só um caractere, como `'x'`; em Rust, `'a` sozinho é outra coisa.
        case character
        /// Depois de uma letra faz parte do texto, como em `don't`.
        case text
    }

    /// Como reconhecer o nome de um campo.
    enum Keys: Sendable { case none, quoted, colon, equals, declaration }

    var keywords: Set<String> = []
    var ignoresCase = false
    var lineComments: [LineComment] = []
    var blockComment: (open: [UInt8], close: [UInt8])?
    /// Do delimitador maior para o menor.
    var strings: [Quote] = []
    var apostrophe = Apostrophe.string
    var marksTypes = true
    var keys = Keys.none
    /// Caracteres que continuam uma palavra, além de letras, números e `_`.
    var wordExtras: [UInt8] = []
    /// `@nome` é um atributo.
    var marksAt = true
    /// `$nome` é uma variável.
    var marksVariables = false
    /// `#nome` é uma diretiva, como `#include`.
    var marksDirectives = false
    /// `#[` abre um atributo, não um comentário.
    var hashBracketIsCode = false
    /// `[nome]` no início da linha abre uma seção.
    var marksSections = false
    /// Só as tags têm cor.
    var isMarkup = false

    static func named(_ language: String) -> SyntaxGrammar? {
        switch language.lowercased() {
        case "swift": swift
        case "javascript", "js", "jsx", "mjs", "cjs": javascript
        case "typescript", "ts", "tsx", "mts", "cts": typescript
        case "python", "py", "python3", "pyi": python
        case "json", "jsonc", "json5": json
        case "go", "golang": go
        case "cs", "csharp", "c#": csharp
        case "java": java
        case "kotlin", "kt", "kts": kotlin
        case "rust", "rs": rust
        case "sql": sql
        case "ruby", "rb", "rake", "gemspec", "podspec": ruby
        case "php": php
        case "c": c
        case "cpp", "c++", "cc", "cxx", "h", "hh", "hpp", "hxx": cpp
        case "objc", "objective-c", "objectivec", "m", "mm": objectiveC
        case "sh", "bash", "zsh", "shell", "ksh": shell
        case "dockerfile", "docker": dockerfile
        case "yaml", "yml": yaml
        case "toml": toml
        case "html", "htm", "xhtml", "xml", "svg", "plist", "xsd", "xsl", "xaml", "csproj", "props", "targets", "storyboard", "xib", "entitlements": markup
        case "css": css
        case "scss", "less": scss
        default: nil
        }
    }

    private static func words(_ text: String) -> Set<String> { Set(text.split(separator: " ").map(String.init)) }
    private static let slashes = [LineComment("//")]
    private static let spacedHash = [LineComment("#", needsSpace: true)]
    private static let cBlock = (open: Array("/*".utf8), close: Array("*/".utf8))
    private static let double = Quote("\""), single = Quote("'"), triple = Quote("\"\"\"", multiline: true)

    private static let swift = SyntaxGrammar(
        keywords: words("actor any as associatedtype async await break case catch class continue default defer deinit do else enum extension fallthrough false fileprivate final for func get guard if import in indirect init inout internal is isolated lazy let mutating nil nonisolated open operator override private protocol public repeat rethrows return self Self set some static struct subscript super switch throw throws true try typealias unowned var weak where while"),
        lineComments: slashes, blockComment: cBlock, strings: [triple, double])

    // MARK: - Web

    private static let scriptWords = "async await break case catch class const continue debugger default delete do else export extends false finally for from function get if import in instanceof let new null of return set static super switch this throw true try typeof undefined var void while with yield"
    private static let scriptStrings = [Quote("`", multiline: true), double, single]
    private static let javascript = SyntaxGrammar(keywords: words(scriptWords), lineComments: slashes, blockComment: cBlock, strings: scriptStrings)
    private static let typescript = SyntaxGrammar(
        keywords: words(scriptWords + " abstract any as asserts boolean declare enum implements infer interface is keyof namespace never number object private protected public readonly satisfies string symbol type unknown"),
        lineComments: slashes, blockComment: cBlock, strings: scriptStrings)

    private static let markup = SyntaxGrammar(
        blockComment: (Array("<!--".utf8), Array("-->".utf8)),
        strings: [Quote("\"", multiline: true, escapes: false), Quote("'", multiline: true, escapes: false)], isMarkup: true)

    private static let css = SyntaxGrammar(blockComment: cBlock, strings: [double, single], marksTypes: false, keys: .declaration,
                                           wordExtras: Array("-".utf8))
    private static let scss: SyntaxGrammar = {
        var grammar = css
        // O `//` de `url(http://…)` não é comentário.
        grammar.lineComments = [LineComment("//", needsSpace: true)]
        grammar.marksVariables = true
        return grammar
    }()

    // MARK: - Configuração

    private static let json = SyntaxGrammar(keywords: words("true false null"), lineComments: slashes, blockComment: cBlock,
                                            strings: [double], marksTypes: false, keys: .quoted)
    private static let yaml = SyntaxGrammar(
        keywords: words("true false null yes no on off True False"), lineComments: spacedHash,
        strings: [double, Quote("'", escapes: false)], apostrophe: .text, marksTypes: false, keys: .colon,
        wordExtras: Array("-./".utf8), marksAt: false)
    private static let toml = SyntaxGrammar(
        keywords: words("true false"), lineComments: [LineComment("#")],
        strings: [triple, Quote("'''", multiline: true, escapes: false), double, Quote("'", escapes: false)], marksTypes: false, keys: .equals,
        wordExtras: Array("-.".utf8), marksAt: false, marksSections: true)
    private static let shell = SyntaxGrammar(
        keywords: words("case do done elif else esac export fi for function if in local readonly return select set source then unset until while exit"),
        lineComments: spacedHash, strings: [Quote("\"", multiline: true), Quote("'", multiline: true, escapes: false)],
        marksTypes: false, wordExtras: Array("-".utf8), marksAt: false, marksVariables: true)
    private static let dockerfile = SyntaxGrammar(
        keywords: words("ADD ARG AS CMD COPY ENTRYPOINT ENV EXPOSE FROM HEALTHCHECK LABEL MAINTAINER ONBUILD RUN SHELL STOPSIGNAL USER VOLUME WORKDIR"),
        lineComments: spacedHash, strings: [double, Quote("'", escapes: false)], apostrophe: .text,
        marksTypes: false, wordExtras: Array("-".utf8), marksAt: false, marksVariables: true)

    // MARK: - Backend

    private static let python = SyntaxGrammar(
        keywords: words("and as assert async await break case class continue def del elif else except False finally for from global if import in is lambda match None nonlocal not or pass raise return self True try while with yield"),
        lineComments: [LineComment("#")], strings: [triple, Quote("'''", multiline: true), double, single])
    private static let go = SyntaxGrammar(
        keywords: words("any bool break byte case chan const continue default defer else error fallthrough false float32 float64 for func go goto if import int int8 int16 int32 int64 interface iota map nil package range return rune select string struct switch true type uint uint8 uint16 uint32 uint64 uintptr var"),
        lineComments: slashes, blockComment: cBlock, strings: [Quote("`", multiline: true, escapes: false), double, single], apostrophe: .character)
    private static let csharp = SyntaxGrammar(
        keywords: words("abstract as async await base bool break byte case catch char checked class const continue decimal default delegate do double else enum event explicit extern false finally fixed float for foreach get global if implicit in init int interface internal is lock long nameof namespace new null object operator out override params partial private protected public readonly record ref required return sbyte sealed set short sizeof static string struct switch this throw true try typeof uint ulong unchecked unsafe ushort using var virtual void volatile when where while with yield"),
        lineComments: slashes, blockComment: cBlock,
        strings: [triple, Quote("@\"", "\"", multiline: true, escapes: false), double, single], apostrophe: .character, marksDirectives: true)
    private static let java = SyntaxGrammar(
        keywords: words("abstract assert boolean break byte case catch char class const continue default do double else enum extends false final finally float for if implements import instanceof int interface long native new null package permits private protected public record return sealed short static strictfp super switch synchronized this throw throws transient true try var void volatile while yield"),
        lineComments: slashes, blockComment: cBlock, strings: [triple, double, single], apostrophe: .character)
    private static let kotlin = SyntaxGrammar(
        keywords: words("abstract actual annotation as break by catch class companion const constructor continue crossinline data do else enum expect external false final finally for fun get if import in infix init inline inner interface internal is lateinit noinline null object open operator out override package private protected public reified return sealed set super suspend tailrec this throw true try typealias val var vararg when where while"),
        lineComments: slashes, blockComment: cBlock, strings: [Quote("\"\"\"", multiline: true, escapes: false), double, single], apostrophe: .character)
    private static let rust = SyntaxGrammar(
        keywords: words("as async await bool break char const continue crate dyn else enum extern f32 f64 false fn for i8 i16 i32 i64 i128 if impl in isize let loop match mod move mut pub ref return self Self static str struct super trait true type u8 u16 u32 u64 u128 union unsafe use usize where while"),
        lineComments: slashes, blockComment: cBlock,
        strings: [Quote("r#\"", "\"#", multiline: true, escapes: false), Quote("r\"", "\"", multiline: true, escapes: false), Quote("\"", multiline: true), single],
        apostrophe: .character)
    private static let sql = SyntaxGrammar(
        keywords: words("add all alter and as asc begin between bigint boolean by cascade case char check column commit constraint create cross date decimal declare default delete desc distinct drop else end exec exists false foreign from full function grant group having if in index inner insert int integer into is join key left like limit not null numeric nvarchar offset on or order outer over partition primary procedure references returning returns right rollback row rows select set smallint table text then timestamp top transaction trigger true truncate union unique update use using uuid values varchar view when where with"),
        ignoresCase: true, lineComments: [LineComment("--")], blockComment: cBlock,
        strings: [Quote("'", multiline: true, escapes: false), Quote("\"", escapes: false)], marksTypes: false, marksAt: false)
    private static let ruby = SyntaxGrammar(
        keywords: words("alias and attr_accessor attr_reader attr_writer begin break case class def defined? do else elsif end ensure extend false for if in include module next nil not or private protected public raise redo require require_relative rescue retry return self super then true undef unless until when while yield"),
        lineComments: spacedHash, strings: [Quote("`"), double, single])
    private static let php = SyntaxGrammar(
        keywords: words("abstract and array as bool break callable case catch class clone const continue declare default do echo else elseif empty enum extends false final finally float fn for foreach function global goto if implements include include_once instanceof insteadof int interface isset iterable list match mixed namespace new null object or print private protected public readonly require require_once return self static string switch throw trait true try unset use var void while yield"),
        lineComments: [LineComment("//"), LineComment("#")], blockComment: cBlock, strings: [double, single],
        marksVariables: true, hashBracketIsCode: true)

    // MARK: - Família C

    private static let cWords = "auto bool break case char const continue default do double else enum extern false float for goto if inline int long register restrict return short signed sizeof static struct switch true typedef union unsigned void volatile while"
    private static let cStrings = [double, single]
    private static let c = SyntaxGrammar(keywords: words(cWords + " NULL"), lineComments: slashes, blockComment: cBlock, strings: cStrings,
                                         apostrophe: .character, marksDirectives: true)
    private static let cpp = SyntaxGrammar(
        keywords: words(cWords + " NULL alignas alignof and catch char8_t char16_t char32_t class co_await co_return co_yield concept consteval constexpr constinit const_cast decltype delete dynamic_cast explicit export final friend mutable namespace new noexcept not nullptr operator or override private protected public reinterpret_cast requires static_assert static_cast template this thread_local throw try typeid typename using virtual wchar_t"),
        lineComments: slashes, blockComment: cBlock, strings: [Quote("R\"(", ")\"", multiline: true, escapes: false)] + cStrings,
        apostrophe: .character, marksDirectives: true)
    private static let objectiveC = SyntaxGrammar(
        keywords: words(cWords + " BOOL NO NULL YES assign atomic copy id in instancetype nil nonatomic nonnull nullable readonly readwrite self strong super weak"),
        lineComments: slashes, blockComment: cBlock, strings: cStrings, apostrophe: .character, marksDirectives: true)
}
