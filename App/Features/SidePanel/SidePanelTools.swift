import SwiftUI
import AppKit
import WebKit
import Domain
import Application

// MARK: Terminal

/// Terminal no diretório da sessão. O shell continua vivo com a aba fechada; o texto volta ao reabrir.
struct TerminalPanelView: View {
    @Environment(AppModel.self) private var model
    let session: AgentSession
    @State private var input = ""
    @FocusState private var focused: Bool

    private var directory: String { session.workingDirectory ?? FileManager.default.homeDirectoryForCurrentUser.path }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: Size.space2) {
                Text(directory).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.head)
                Spacer()
                IconButton(symbol: "stop.circle", label: "Interromper comando (Ctrl+C)", size: 24) {
                    Task { await model.terminals.send(session.id, "\u{03}") }
                }
                IconButton(symbol: "trash", label: "Limpar terminal", size: 24) { model.terminals.clear(session.id) }
                IconButton(symbol: "arrow.clockwise", label: "Reiniciar terminal", size: 24) {
                    Task { await model.terminals.restart(session.id, directory: directory) }
                }
            }
            .padding(.horizontal, Size.space3).padding(.vertical, Size.space1)
            if let error = model.terminals.error(session.id) {
                InlineNotice(tone: .error, title: error, detail: nil) { EmptyView() }.padding(Size.space2)
            }
            OutputTextView(text: model.terminals.text(session.id), droppedLines: model.terminals.droppedLines(session.id),
                           style: OutputTextStyle(size: 12), label: "Saída do terminal", identifier: "terminal-output",
                           inset: Size.space3, followsEnd: true)
            .background(Palette.canvas)
            HStack(spacing: Size.space2) {
                Text(model.terminals.isRunning(session.id) ? "$" : "×").font(.system(size: 12, design: .monospaced))
                    .foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
                TextField("Comando", text: $input)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(size: 12, design: .monospaced))
                    .focused($focused)
                    .onSubmit {
                        let line = input
                        input = ""
                        Task { await model.terminals.send(session.id, line + "\n") }
                        focused = true
                    }
                    .disabled(!model.terminals.isRunning(session.id))
                    .accessibilityLabel("Comando do terminal")
                    .accessibilityIdentifier("terminal-input")
            }
            .padding(Size.space3)
        }
        .task(id: session.id) {
            await model.terminals.start(session.id, directory: directory)
        }
    }
}

// MARK: Arquivos

/// Navegador de arquivos da pasta da sessão com visualizador e edição simples de texto.
struct FileBrowserView: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID
    let root: String
    @State private var selected: String?
    @State private var editor = FileEditorModel()
    @State private var items: [URL] = []

    var body: some View {
        VSplitView {
            List(selection: $selected) {
                ForEach(items, id: \.path) { FileTreeNode(url: $0, depth: 1) }
            }
            .listStyle(.sidebar)
            .frame(minHeight: 140)
            .accessibilityIdentifier("file-tree")
            VStack(alignment: .leading, spacing: Size.space2) {
                if let selected {
                    @Bindable var editor = editor
                    HStack {
                        Text((selected as NSString).lastPathComponent).type(Typo.bodyEmphasis).lineLimit(1)
                        Spacer()
                        Button("Ao contexto") {
                            model.sessions.addContext(sessionID, ContextItem(kind: .file, source: nil, title: (selected as NSString).lastPathComponent,
                                                                             externalID: selected, scope: (selected as NSString).deletingLastPathComponent))
                        }
                        .clickableCursor()
                        Button("Salvar") { save() }.clickableCursor().disabled(!editor.canSave)
                            .keyboardShortcut("s", modifiers: [.command, .option])
                    }
                    .buttonStyle(WSButtonStyle(variant: .secondary))
                    if let notice = editor.notice {
                        Text(notice).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                    } else if editor.isLoaded {
                        TextEditor(text: $editor.text)
                            .font(.system(size: 12, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .background(Palette.canvas)
                            .accessibilityLabel("Conteúdo de \((selected as NSString).lastPathComponent)")
                    }
                } else {
                    EmptyState(message: "Escolha um arquivo para ver ou editar.")
                }
            }
            .padding(Size.space3)
            .frame(minHeight: 160)
        }
        .task(id: root) { items = await FileSource.local.list(URL(fileURLWithPath: root)) }
        .onChange(of: selected) { _, path in Task { await editor.open(path) } }
    }

    private func save() {
        Task {
            do {
                try await editor.save()
                model.showToast("Arquivo salvo.")
            } catch {
                model.showToast("Não foi possível salvar: \(error.localizedDescription)")
            }
        }
    }
}

private struct FileTreeNode: View {
    let url: URL
    let depth: Int
    @State private var expanded = false
    @State private var items: [URL] = []

    var body: some View {
        if url.hasDirectoryPath {
            DisclosureGroup(isExpanded: $expanded) {
                if expanded { ForEach(items, id: \.path) { FileTreeNode(url: $0, depth: depth + 1) } }
            } label: {
                Label(url.lastPathComponent, systemImage: "folder").type(Typo.caption)
            }
            .clickableCursor()
            // Lê a pasta ao abrir; abrir de novo atualiza.
            .task(id: expanded) { if expanded, depth < 12 { items = await FileSource.local.list(url) } }
        } else {
            Label(url.lastPathComponent, systemImage: "doc").type(Typo.caption).clickableCursor().tag(url.path)
        }
    }
}

// MARK: Navegador

/// Mantém um `WKWebView` por sessão, para a página não recarregar ao trocar de aba.
@MainActor
final class BrowserStore {
    private var views: [SessionID: WKWebView] = [:]
    private var handlers: [SessionID: PickerHandler] = [:]

    func webView(for id: SessionID, onPick: @escaping (PickedElement) -> Void) -> WKWebView {
        handlers[id]?.onPick = onPick
        if let view = views[id] { return view }
        let handler = PickerHandler(onPick: onPick)
        let config = WKWebViewConfiguration()
        config.userContentController.add(handler, name: "mwPicker")
        config.websiteDataStore = .nonPersistent()
        let view = WKWebView(frame: .zero, configuration: config)
        view.setAccessibilityIdentifier("browser-web-view")
        views[id] = view
        handlers[id] = handler
        return view
    }

    func remove(_ id: SessionID) {
        views[id] = nil
        handlers[id] = nil
    }

    /// Destaca o elemento sob o cursor; o clique envia seletor, texto e HTML resumido ao app.
    static let pickerScript = """
    (function(){ if (window.__mwPick) return; window.__mwPick = true;
      const box = document.createElement('div');
      box.style.cssText = 'position:fixed;pointer-events:none;border:2px solid #4c8dff;background:rgba(76,141,255,.15);z-index:2147483647';
      document.documentElement.appendChild(box);
      function sel(e){ if (e.id) return '#' + e.id; const p = [];
        while (e && e.nodeType === 1 && p.length < 5) { let s = e.tagName.toLowerCase();
          if (e.classList.length) s += '.' + Array.from(e.classList).slice(0, 2).join('.');
          p.unshift(s); e = e.parentElement; }
        return p.join(' > '); }
      function move(ev){ const r = ev.target.getBoundingClientRect();
        Object.assign(box.style, {left: r.left + 'px', top: r.top + 'px', width: r.width + 'px', height: r.height + 'px'}); }
      function cleanup(){ document.removeEventListener('mousemove', move, true); document.removeEventListener('click', click, true);
        box.remove(); window.__mwPick = false; }
      function click(ev){ ev.preventDefault(); ev.stopPropagation(); const t = ev.target; cleanup();
        window.webkit.messageHandlers.mwPicker.postMessage({selector: sel(t), text: (t.innerText || '').slice(0, 500),
          html: t.outerHTML.slice(0, 1500), url: location.href}); }
      document.addEventListener('mousemove', move, true); document.addEventListener('click', click, true); })();
    """
}

struct PickedElement: Identifiable {
    let id = UUID()
    var selector: String
    var text: String
    var html: String
    var url: String
}

final class PickerHandler: NSObject, WKScriptMessageHandler {
    var onPick: (PickedElement) -> Void
    init(onPick: @escaping (PickedElement) -> Void) { self.onPick = onPick }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
        guard let body = message.body as? [String: Any] else { return }
        onPick(PickedElement(selector: body["selector"] as? String ?? "", text: body["text"] as? String ?? "",
                             html: body["html"] as? String ?? "", url: body["url"] as? String ?? ""))
    }
}

private struct WebViewHost: NSViewRepresentable {
    let view: WKWebView
    func makeNSView(context: Context) -> WKWebView { view }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}

/// Navegador para servidores locais, com seletor de elemento e anotação enviada ao compositor.
struct BrowserPanelView: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID
    @State private var address = "http://localhost:3000"
    @State private var picked: PickedElement?
    @State private var note = ""

    var body: some View {
        let web = model.browsers.webView(for: sessionID) { element in picked = element }
        VStack(spacing: 0) {
            HStack(spacing: Size.space2) {
                IconButton(symbol: "chevron.left", label: "Voltar", size: 24) { web.goBack() }
                IconButton(symbol: "arrow.clockwise", label: "Recarregar", size: 24) { web.reload() }
                TextField("Endereço", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { load(web) }
                    .accessibilityIdentifier("browser-address")
                IconButton(symbol: "cursorarrow.rays", label: "Escolher elemento da página", size: 24) {
                    web.evaluateJavaScript(BrowserStore.pickerScript)
                }
                IconButton(symbol: "camera", label: "Enviar captura da página ao compositor", size: 24) { snapshot(web) }
            }
            .padding(Size.space2)
            WebViewHost(view: web)
        }
        .onAppear { if web.url == nil { load(web) } else { address = web.url?.absoluteString ?? address } }
        .sheet(item: $picked) { element in
            VStack(alignment: .leading, spacing: Size.space3) {
                Text("Anotar elemento").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
                Text(element.selector).font(.system(size: 12, design: .monospaced)).textSelection(.enabled)
                if !element.text.isEmpty { Text(element.text).type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(4) }
                TextField("O que o agente deve fazer com este elemento?", text: $note, axis: .vertical)
                    .textFieldStyle(.roundedBorder).lineLimit(3...6)
                HStack {
                    Spacer()
                    Button("Cancelar") { picked = nil }.clickableCursor().keyboardShortcut(.cancelAction)
                    Button("Enviar ao compositor") {
                        let scope = "URL: \(element.url)\nSeletor: \(element.selector)\nTexto: \(element.text)\nHTML: \(element.html)"
                        model.attachToComposer(note: "Elemento: \(element.selector)", scope: scope, comment: note, url: element.url, to: sessionID)
                        note = ""
                        picked = nil
                    }
                    .buttonStyle(WSButtonStyle(variant: .primary)).keyboardShortcut(.defaultAction)
                }
            }
            .padding(Size.space6).frame(width: 460)
        }
    }

    private func load(_ web: WKWebView) {
        var text = address.trimmingCharacters(in: .whitespaces)
        if !text.contains("://") { text = "http://" + text }
        guard let url = URL(string: text) else { model.showToast("Endereço inválido."); return }
        address = text
        web.load(URLRequest(url: url))
    }

    private func snapshot(_ web: WKWebView) {
        web.takeSnapshot(with: nil) { image, _ in
            guard let image, let tiff = image.tiffRepresentation else { model.showToast("Não foi possível capturar a página."); return }
            if let error = model.capture.attachImage(tiff, name: "Página \(web.title ?? "")", to: sessionID) { model.showToast(error) }
            else { model.showToast("Captura da página anexada.") }
        }
    }
}

// MARK: Dispositivo

/// Simulador iOS ou emulador Android espelhado por capturas periódicas, com envio da tela ao compositor.
struct DevicePanelView: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID
    @State private var devices: [DeviceTarget] = []
    @State private var selected: String?
    /// Espelho do dispositivo escolhido, dividido com os outros painéis que o mostram.
    @State private var mirror: DeviceMirror?
    @State private var listError: String?
    @State private var mirroring = true

    private var device: DeviceTarget? { devices.first { $0.id == selected } }

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            HStack {
                Picker("Dispositivo", selection: $selected) {
                    ForEach(devices) { d in
                        Text("\(d.name)\(d.isRunning ? "" : " (desligado)")").tag(Optional(d.id))
                    }
                }
                .clickableCursor()
                .accessibilityIdentifier("device-picker")
                IconButton(symbol: "arrow.clockwise", label: "Atualizar dispositivos", size: 24) { Task { await reload() } }
            }
            Toggle("Espelhar tela", isOn: $mirroring).clickableCursor()
            if let error = listError ?? mirror?.error { Text(error).type(Typo.caption).foregroundStyle(Palette.textSecondary) }
            if let mirror, mirror.deviceID == device?.id, let frame = mirror.frame {
                Image(nsImage: frame).resizable().scaledToFit()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityLabel("Tela de \(device?.name ?? "dispositivo")")
            } else if devices.isEmpty {
                EmptyState(message: "Nenhum simulador ou emulador encontrado.",
                           detail: "Ligue um iOS Simulator (Xcode) ou um Android Emulator (adb).")
            }
            Spacer(minLength: 0)
            Button("Enviar tela ao compositor") {
                guard let device else { return }
                Task {
                    if let message = await model.capture.attachDevice(device, to: sessionID) { model.showToast(message) }
                    else { model.showToast("Tela de \(device.name) anexada.") }
                }
            }
            .buttonStyle(WSButtonStyle(variant: .primary))
            .disabled(device?.isRunning != true)
        }
        .padding(Size.space4)
        .task { await reload() }
        .onChange(of: device?.id) { mirror = device.map { model.mirrors.mirror(for: $0) } }
        .modifier(UsesRound(round: mirroring && device?.isRunning == true ? mirror?.round : nil))
    }

    private func reload() async {
        do {
            devices = try await model.capture.devices()
            listError = nil
            if selected == nil || !devices.contains(where: { $0.id == selected }) { selected = devices.first?.id }
        } catch {
            listError = WorkspaceErrorText.describe(error)
        }
    }
}

// MARK: Captura de janela

/// Lista as janelas do Mac e anexa a escolhida ao rascunho (imagem, app, título e texto de acessibilidade).
struct WindowPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let sessionID: SessionID
    @State private var windows: [CapturableWindow] = []
    @State private var error: String?
    @State private var loading = true

    var body: some View {
        VStack(alignment: .leading, spacing: Size.space3) {
            Text("Capturar janela").type(Typo.sectionTitle).accessibilityAddTraits(.isHeader)
            Text("Na primeira captura o macOS pede permissão de gravação de tela. O texto da janela usa a permissão de acessibilidade, se concedida.")
                .type(Typo.caption).foregroundStyle(Palette.textSecondary)
            if let error { Text(error).type(Typo.body).foregroundStyle(Palette.textSecondary) }
            if loading { ProgressView().controlSize(.small) }
            ScrollView {
                VStack(alignment: .leading, spacing: Size.space1) {
                    ForEach(windows) { window in
                        Button { capture(window) } label: {
                            VStack(alignment: .leading) {
                                Text(window.appName).type(Typo.bodyEmphasis)
                                if !window.title.isEmpty { Text(window.title).type(Typo.caption).foregroundStyle(Palette.textSecondary) }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(Size.space2)
                            .contentShape(Rectangle())
                        }
                        .clickableCursor()
                        .buttonStyle(.plain)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Palette.surface))
                        .accessibilityLabel("Capturar \(window.displayName)")
                    }
                }
            }
            .frame(minHeight: 220)
            HStack { Spacer(); Button("Fechar") { dismiss() }.clickableCursor().keyboardShortcut(.cancelAction) }
        }
        .padding(Size.space6)
        .frame(width: 480, height: 420)
        .task {
            do { windows = try await model.capture.windows() } catch { self.error = WorkspaceErrorText.describe(error) }
            loading = false
        }
    }

    private func capture(_ window: CapturableWindow) {
        Task {
            if let message = await model.capture.attachWindow(window, to: sessionID) {
                error = message
            } else {
                model.showToast("Janela \(window.displayName) anexada.")
                dismiss()
            }
        }
    }
}
