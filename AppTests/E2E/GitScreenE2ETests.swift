import AppKit
import Testing
import Domain

/// Ligação entre a tela do Git e o controlador. As regras estão em `GitPanelTests`; aqui só entra o que depende da
/// tela montada: botões, seleção na lista e o que é refeito ao digitar.
@MainActor
@Suite("Git na tela", .serialized)
struct GitScreenE2ETests {
    private static let clean = SampleGit.files.filter { $0.state != "UU" }

    private func open(_ sample: SampleGit, _ body: (HeadlessApp, GitController) async throws -> Void) async throws {
        try await HeadlessApp.run(git: sample.port) { app in
            let git = app.model.git
            await git.setWorkspace(SampleGit.root)
            try await app.press("Git")
            try await app.waitUntil("detalhes") { git.details[SampleGit.root]?.head != nil }
            try await body(app, git)
        }
    }

    @Test("preparar todas e fazer commit pelos botões")
    func stageAndCommit() async throws {
        let sample = SampleGit(files: Self.clean)
        try await open(sample) { app, git in
            try await app.press("Preparar todas")
            try await app.waitUntil("tudo preparado") { git.statuses[SampleGit.root]?.changes.allSatisfy { $0.group == .staged } == true }
            git.draft = "mensagem"
            try await app.press("Fazer commit (7)")
            try await app.wait("árvore limpa") { app.text(containing: "Não há alterações em MyWorkStation") }
            #expect(sample.actions.map { $0[0] } == ["add", "commit"])
            try await app.waitUntil("aviso do commit") { app.model.toast?.contains("criado") == true }
        }
    }

    @Test("abrir um arquivo marca a linha e mostra o diff; recolher a barra a tira da tela")
    func openFileAndHideSidebar() async throws {
        try await open(SampleGit()) { app, _ in
            try await app.press("App/Features/Git/GitController.swift")
            try await app.wait("linha marcada") {
                app.button("App/Features/Git/GitController.swift").flatMap { $0.value.contains("selecionado") ? $0 : nil }
            }
            try await app.press("Recolher barra do Git")
            try await app.waitUntil("barra recolhida") { app.button("Preparar todas") == nil }
            try await app.press("Mostrar barra do Git")
            try await app.wait("barra de volta") { app.button("Preparar todas") }
        }
    }

    @Test("digitar a mensagem não refaz a lista de arquivos")
    func typingDoesNotRebuildTheList() async throws {
        try await open(SampleGit()) { app, git in
            try await app.waitUntil("consultas iniciais") { !git.isLoading && git.busy.isEmpty }
            for _ in 0..<10 { try await Task.sleep(for: .milliseconds(20)); app.window.contentView?.layoutSubtreeIfNeeded() }
            BodyCounter.counts = [:]
            defer { BodyCounter.counts = nil }
            for letter in "mensagem" {
                git.draft.append(letter)
                app.window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(BodyCounter.counts?["GitSections", default: 0] == 0)
            #expect(BodyCounter.counts?["GitSidebar", default: 0] == 0)
        }
    }

    @Test("as letras mudam o diff com o foco nele e viram texto na mensagem")
    func lettersActOnlyOnTheDiff() async throws {
        try await open(SampleGit(files: Self.clean)) { app, git in
            try await app.press("App/Features/Git/GitController.swift")
            _ = try await app.wait("diff") { app.button("Preparar bloco") }
            app.pressLetters("jv")
            try await app.waitUntil("bloco 2, em linha") { git.screen.currentHunk == 1 && !git.screen.isSplit }
            let content = try #require(app.window.contentView)
            let editor = try #require(HeadlessApp.view(NSTextView.self, in: content))
            app.window.makeFirstResponder(editor)
            app.pressLetters("kv")
            try await app.waitUntil("texto na mensagem") { git.draft == "kv" }
            #expect(git.screen.currentHunk == 1)
            #expect(!git.screen.isSplit)
        }
    }

    // É e2e porque depende do editor montado na lista, do foco nele e do ⌘S chegar ao botão da tela.
    @Test("apagar linhas no lado direito e salvar com ⌘S grava o arquivo e atualiza a tela")
    func editTheRightSide() async throws {
        let path = "App/Features/Git/GitController.swift"
        let sample = SampleGit(files: Self.clean)
        try await open(sample) { app, git in
            try await app.press(path)
            let content = try #require(app.window.contentView)
            let block = try await app.wait("editor do bloco") { HeadlessApp.view(GitSplitHunkView.self, in: content) }
            #expect(app.window.makeFirstResponder(block.new))
            try await app.waitUntil("altura do bloco") { block.frame.height == block.tops.last }
            let before = block.frame.height
            let removed = "    private(set) var diffLayout: DiffLayout = .sideBySide\n    private(set) var showBlame = false\n"
            BodyCounter.counts = [:]
            defer { BodyCounter.counts = nil }
            block.new.insertText("", replacementRange: (block.new.string as NSString).range(of: removed))
            _ = try await app.wait("botão Salvar") { app.button("Salvar") }
            #expect(app.button("Preparar bloco") == nil)
            try await app.waitUntil("bloco encolheu") { block.frame.height == block.tops.last && block.frame.height < before }
            #expect(app.window.firstResponder === block.new)
            // Só a primeira tecla muda a tela; as outras ficam no editor.
            let refreshes = BodyCounter.counts?["GitDiffTable", default: 0]
            for letter in "xyz" {
                block.new.insertText(String(letter), replacementRange: block.new.selectedRange())
                app.window.contentView?.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(20))
            }
            #expect(BodyCounter.counts?["GitDiffTable", default: 0] == refreshes)
            for _ in 0..<3 { block.new.deleteBackward(nil) }

            let save = try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                                     windowNumber: app.window.windowNumber, context: nil, characters: "s",
                                                     charactersIgnoringModifiers: "s", isARepeat: false, keyCode: 1))
            #expect(app.window.performKeyEquivalent(with: save))
            try await app.waitUntil("arquivo gravado") { sample.state.withLock { $0.working[path] } != nil }
            #expect(sample.state.withLock { $0.working[path] } == SampleGit.diffWorking.replacingOccurrences(of: removed, with: ""))
            _ = try await app.wait("ações de volta") { app.button("Preparar bloco") }
            #expect(app.button("Salvar") == nil)
        }
    }

    // É e2e porque depende dos botões de cada painel e do editor do resultado estarem ligados à mesma resolução.
    @Test("resolver o conflito pelos painéis, com um trecho escrito à mão, grava e prepara o arquivo")
    func resolvesConflict() async throws {
        let sample = SampleGit()
        try await open(sample) { app, git in
            let change = try #require(git.statuses[SampleGit.root]?.changes.first { $0.group == .conflict })
            await git.select(change, at: SampleGit.root)
            _ = try await app.wait("conflito") { app.button("Aplicar conflito 1, sua versão") }
            #expect(app.button("Aplicar merge")?.isEnabled == false)
            try await app.press("Aplicar conflito 1, sua versão")
            try await app.press("Ignorar conflito 1, versão recebida")
            let session = try #require(git.mergeSession(change, at: SampleGit.root))
            session.merge?.applyChanges()
            let second = try #require(session.merge?.chunks.last { $0.kind == .conflict })
            session.merge?.edit(second.id, text: "        manual()")
            try await app.waitUntil("confirmar o texto") { app.button("Usar este texto, conflito 2") != nil }
            try await app.press("Usar este texto, conflito 2")
            try await app.waitUntil("pronto") { app.button("Aplicar merge")?.isEnabled == true }
            try await app.press("Aplicar merge")
            try await app.waitUntil("arquivo preparado") { git.selectedChange?.path == change.path && git.selectedChange?.group == .staged }
            let written = try #require(sample.state.withLock { $0.working[change.path] })
            #expect(written.contains("CGFloat { 312 }") && written.contains("manual()") && written.contains("compactHeader"))
            #expect(!GitConflict.hasMarkers(written))
        }
    }

    // É e2e porque depende da linha do grafo, dos arquivos da página e do teclado estarem ligados às abas.
    @Test("abrir um commit pelo grafo, um arquivo dele e os atalhos com ?")
    func openCommitFromGraph() async throws {
        try await open(SampleGit(files: Array(Self.clean.prefix(1)))) { app, git in
            _ = try await app.wait("commit no grafo") { app.button("fix(diff): corrige rolagem horizontal") }
            try await app.press("fix(diff): corrige rolagem horizontal")
            let file = "Abrir App/Features/Git/GitSidebar.swift neste commit"
            _ = try await app.wait("arquivos do commit") { app.button(file) }
            #expect(app.text(containing: "Marina Reis") != nil)
            app.pressLetters("?")
            #expect(git.screen.sheet?.id == "shortcuts")
            git.screen.sheet = nil
            try await app.press(file)
            try await app.waitUntil("diff do arquivo") { git.diff != nil }
            #expect(git.openTabs.items.count == 2)
        }
    }
}
