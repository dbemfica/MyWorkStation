import Testing
import Domain
@testable import Application

@Suite("Atalhos do compositor: dica, @ e !")
struct ComposerShortcutsTests {
    @Test("a dica ensina os atalhos; a sugestão do agente tem prioridade")
    func placeholder() {
        #expect(ComposerPlaceholder.text(suggestion: nil, hasFolder: true) == "Peça qualquer coisa. @ arquivos, $ skills, / comandos, ! terminal")
        #expect(ComposerPlaceholder.text(suggestion: nil, hasFolder: false) == "Peça qualquer coisa. $ skills, / comandos, ! terminal")
        #expect(ComposerPlaceholder.text(suggestion: "Rode os testes", hasFolder: true) == "Rode os testes   (Tab para usar)")
    }

    @Test("@ abre no início da palavra ou depois de parêntese e aceita caminhos")
    func fileTrigger() {
        #expect(ComposerTrigger.detect(in: "veja @App/Ação.sw", cursor: 17) == ComposerTrigger(kind: .file, query: "App/Ação.sw", location: 5, length: 12))
        #expect(ComposerTrigger.detect(in: "(@src", cursor: 5) == ComposerTrigger(kind: .file, query: "src", location: 1, length: 4))
        #expect(ComposerTrigger.detect(in: "@", cursor: 1)?.query == "")
        for text in ["ana@exemplo", "@a.swift:12", "@\"a b"] {
            #expect(ComposerTrigger.detect(in: text, cursor: text.utf16.count) == nil, "\(text)")
        }
    }

    @Test("a menção usa aspas só quando o caminho tem espaço")
    func mention() {
        #expect(FileMention.text("a/b.swift") == "@a/b.swift ")
        #expect(FileMention.text("a b/c.md") == "@\"a b/c.md\" ")
    }

    @Test("! no início do rascunho vira comando")
    func shellDraft() {
        #expect(ShellDraft.mode(of: "! git status ") == .shell(canRun: true))
        #expect(ShellDraft.command(in: "! git status ") == "git status")
        #expect(ShellDraft.mode(of: "! ") == .shell(canRun: false))
        #expect(ShellDraft.command(in: "!") == nil)
        for text in ["", " !ls", "oi!"] { #expect(ShellDraft.mode(of: text) == .message) }
    }

    @Test("no modo terminal nenhum menu abre")
    func noMenusInShell() {
        for text in ["!echo $HOME", "!ls :a", "!cat @src"] {
            #expect(ComposerTrigger.detect(in: text, cursor: text.utf16.count) == nil)
        }
    }
}
