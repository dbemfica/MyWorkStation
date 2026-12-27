import AppKit
import Testing

@MainActor
@Suite("Arrastar anexos para a conversa")
struct AttachmentDropTests {
    private let files = ["relatorio.pdf", "planilha.xlsx", "video.mp4"].map { URL(fileURLWithPath: "/exemplo/\($0)") }

    /// Área com o registro do que ela avisou.
    @MainActor private final class Log {
        let view = AttachmentDropView()
        var hovers: [String?] = []
        var drops: [ComposerPaste] = []

        init() {
            view.onHover = { [unowned self] in hovers.append($0) }
            view.onDrop = { [unowned self] in drops.append($0) }
        }
    }

    @Test("aceita qualquer arquivo e imagem, e não intercepta cliques")
    func registersFilesAndImages() {
        let view = Log().view
        view.frame = NSRect(x: 0, y: 0, width: 100, height: 100)
        #expect(Set(view.registeredDraggedTypes).isSuperset(of: [.fileURL, .png, .tiff]))
        #expect(view.hitTest(NSPoint(x: 50, y: 50)) == nil)
    }

    @Test("o aviso aparece ao entrar e some ao sair ou cancelar")
    func hoverTurnsOnAndOff() {
        let log = Log()
        let drag = FakeDrag(files: files)
        defer { drag.release() }
        #expect(log.view.draggingEntered(drag) == .copy)
        #expect(log.view.draggingUpdated(drag) == .copy)
        #expect(log.hovers == ["3 arquivos"], "mover o ponteiro não avisa de novo")
        log.view.draggingExited(drag)
        #expect(log.hovers == ["3 arquivos", nil])

        _ = log.view.draggingEntered(drag)
        log.view.draggingEnded(drag)
        #expect(log.hovers.last == .some(nil))
        #expect(log.drops.isEmpty)
    }

    @Test("soltar entrega tudo uma vez e desliga o aviso")
    func dropDeliversOnce() throws {
        let log = Log()
        let drag = FakeDrag(files: files)
        defer { drag.release() }
        _ = log.view.draggingEntered(drag)
        #expect(log.view.prepareForDragOperation(drag))
        #expect(log.view.performDragOperation(drag))
        log.view.draggingEnded(drag)
        #expect(log.hovers == ["3 arquivos", nil])
        #expect(log.drops.count == 1)
        guard case .files(let urls)? = log.drops.first else { Issue.record("deveria entregar arquivos"); return }
        #expect(urls.map(\.lastPathComponent) == files.map(\.lastPathComponent))
    }

    @Test("imagem sem arquivo também é aceita")
    func rawImage() {
        let log = Log()
        let drag = FakeDrag(png: DroppedSamples.png)
        defer { drag.release() }
        #expect(log.view.draggingEntered(drag) == .copy)
        #expect(log.hovers == ["1 imagem"])
        #expect(log.view.performDragOperation(drag))
        guard case .image? = log.drops.first else { Issue.record("deveria entregar a imagem"); return }
    }

    @Test("texto não é anexo da conversa", arguments: ["curto", String(repeating: "longo ", count: 5_000)])
    func textIsIgnored(text: String) {
        let log = Log()
        let drag = FakeDrag(text: text)
        defer { drag.release() }
        #expect(log.view.draggingEntered(drag) == [])
        #expect(!log.view.performDragOperation(drag))
        #expect(log.hovers.isEmpty && log.drops.isEmpty)
    }

    @Test("a contagem diz o que está sendo arrastado")
    func summary() {
        func text(_ names: String...) -> String {
            AttachmentDropSummary.text(for: .files(names.map { URL(fileURLWithPath: "/exemplo/\($0)", isDirectory: $0.hasSuffix("/")) }))
        }
        #expect(text("a.pdf") == "1 arquivo")
        #expect(text("a.png") == "1 imagem")
        #expect(text("a.png", "b.HEIC") == "2 imagens")
        #expect(text("a.png", "b.mov") == "2 arquivos")
        #expect(text("pasta/") == "1 pasta")
        #expect(text("pasta/", "a.csv") == "2 itens")
    }

    @Test("o campo de texto deixa arquivos e imagens para a conversa e continua aceitando texto")
    func composerOnlyTakesText() {
        let editor = SubmitTextView()
        editor.isRichText = false
        let types = Set(editor.acceptableDragTypes.map(\.rawValue))
        // O AppKit devolve os nomes antigos dos tipos.
        #expect(types.isDisjoint(with: ["public.file-url", "public.png", "public.tiff", "NSFilenamesPboardType",
                                        "Apple PNG pasteboard type", "NeXT TIFF v4.0 pasteboard type"]))
        #expect(!types.isDisjoint(with: ["public.utf8-plain-text", "NSStringPboardType"]))
    }
}
