import Domain
import Foundation
import Testing

@Suite("Arquivos gerados pelo agente") struct GeneratedFilesTests {
    @Test func documentsHaveCardsAndCodeDoesNot() {
        for name in ["a.png", "a.PDF", "a.docx", "a.doc", "a.xls", "a.xlsx", "a.pptx", "a.csv", "a.numbers", "a.mp4", "a.zip"] {
            #expect(GeneratedFiles.isDocument(name), "\(name)")
        }
        for name in ["a.swift", "a.md", "a.txt", "a.json", "a", "pdf", ".pdf"] {
            #expect(!GeneratedFiles.isDocument(name), "\(name)")
        }
    }

    @Test func readsDelimitedAndBarePaths() {
        let text = """
        Pronto: [Relatório](/tmp/exemplo/Relat%C3%B3rio%20final.pdf) e ![capa](<imagens/capa 1.png> "Capa").
        A planilha é `Vendas de maio.xlsx`; veja também ~/Documentos/dados.csv, "Minha carta.docx" e **slides.pptx**.
        Ficou em file:///tmp/exemplo/som%201.mp3.
        """
        let paths = GeneratedFiles.mentionedPaths(in: text)
        for expected in ["/tmp/exemplo/Relatório final.pdf", "imagens/capa 1.png", "Vendas de maio.xlsx",
                         "~/Documentos/dados.csv", "Minha carta.docx", "slides.pptx", "/tmp/exemplo/som 1.mp3"] {
            #expect(paths.contains(expected), "\(expected) em \(paths)")
        }
    }

    @Test func readsPathsInsideCodeBlocksAndNamesWithParentheses() {
        let paths = GeneratedFiles.mentionedPaths(in: "```\nopen saida/final.pdf\n```\n[cópia](copia(1).pdf)")
        #expect(paths.contains("saida/final.pdf"))
        #expect(paths.contains("copia(1).pdf"))
    }

    @Test func ignoresWebAddressesAndCode() {
        let text = "[guia](https://exemplo.invalid/guia.pdf) http://exemplo.invalid/a.png `main.swift` ![x](data:image/png;base64,AA.png)"
        #expect(GeneratedFiles.mentionedPaths(in: text).isEmpty)
    }

    @Test func repeatedPathsAppearOnceAndThereIsALimit() {
        #expect(GeneratedFiles.mentionedPaths(in: "`a.pdf` a.pdf [a](a.pdf)") == ["a.pdf"])
        let many = (1...500).map { "`f\($0).pdf`" }.joined(separator: " ")
        #expect(GeneratedFiles.mentionedPaths(in: many).count == GeneratedFiles.candidateLimit)
    }

    @Test func changedDocumentsSkipDeletedFilesAndCode() {
        let files = PatchFile.split("""
        diff --git a/saida/relatório final.pdf b/saida/relatório final.pdf
        new file mode 100644
        Binary files /dev/null and b/saida/relatório final.pdf differ
        diff --git a/velho.pdf b/velho.pdf
        deleted file mode 100644
        Binary files a/velho.pdf and /dev/null differ
        diff --git a/main.swift b/main.swift
        index 1..2 100644
        """)
        #expect(GeneratedFiles.changedPaths(in: files) == ["saida/relatório final.pdf"])
    }
}
