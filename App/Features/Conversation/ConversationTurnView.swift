import SwiftUI
import Domain
import Application

/// Arquivos lidos dos diffs que o agente informou nas ações. Separa de novo só quando algum diff muda.
@MainActor
final class ActivityFiles {
    private var outputs: [String] = []
    private var files: [PatchFile] = []
    /// Separações feitas de fato; usado pelos testes.
    private(set) var splits = 0

    func files(in items: [ActivityItem]) -> [PatchFile] {
        let outputs = items.filter { $0.kind == .fileChange }.map(\.output)
        guard outputs != self.outputs else { return files }
        self.outputs = outputs
        splits += 1
        var byPath: [String: PatchFile] = [:]
        for output in outputs {
            for file in PatchFile.split(output) { byPath[file.path] = file }
        }
        files = byPath.values.sorted { $0.path < $1.path }
        return files
    }
}

struct ConversationTurnView: View {
    @Environment(AppModel.self) private var model
    let turn: ConversationTurn
    let timeline: SessionTimeline
    let projection: SessionProjection
    @State private var documents: [GeneratedFile] = []

    private var showsGeneratedFilesHere: Bool { !turn.continues || model.preferences.hideToolCalls }

    var body: some View {
        let _ = BodyCounter.hit("ConversationTurnView")
        VStack(alignment: .leading, spacing: Size.conversationGap) {
            header.entrance(key: turn.id)
            ForEach(turn.segments) { segment in
                if let message = segment.message { LiveMessageView(id: message.id, timeline: timeline, projection: projection) }
                if !model.preferences.hideToolCalls, segment.hasActivity {
                    TurnSegmentActivityView(segment: segment, timeline: timeline, projection: projection)
                        .entrance(key: segment.entranceKey)
                }
            }
            ForEach(turn.generatedImages) { GeneratedImageView(item: $0, session: projection.id) }
            if showsGeneratedFilesHere, !documents.isEmpty { GeneratedFilesView(files: documents) }
            // O turno que segue em outros blocos mostra os arquivos gerados e o total depois do último deles.
            if !turn.continues { TurnFilesView(turn: turn, projection: projection) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(TurnGeneratedFilesLoader(turn: turn, projection: projection, active: showsGeneratedFilesHere, documents: $documents))
    }

    private var header: some View {
        HStack(spacing: Size.space2) {
            Group {
                if let id = turn.providerID, let asset = ModelProviderIcon.asset(for: id) {
                    ModelProviderIcon(asset: asset, usesDesktopMark: true)
                } else {
                    Image(systemName: "sparkle")
                }
            }
            .frame(width: 18, height: 18)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(turn.providerID.map { .verbatim(model.agentShortName($0)) } ?? UIText(.conversationAgent))

            if let label = turn.selection.flatMap(model.turnLabel) {
                Text(label).type(Typo.metadata).foregroundStyle(Palette.textSecondary).lineLimit(1).truncationMode(.tail)
            }
            // Com pouca largura, só o texto do modelo é cortado.
            Text(statusLabel).type(Typo.metadata).foregroundStyle(turn.status.tone.foreground).fixedSize()
            if turn.status == .working {
                TimelineView(.periodic(from: .now, by: 1)) { context in
                    if let time = turn.duration(at: context.date) {
                        durationLabel(UIText { [time = DurationFormat.text(time)] text in .activityElapsed(time: text(time)) })
                    }
                }
            } else if let time = turn.duration(at: .now) {
                durationLabel(DurationFormat.text(time))
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func durationLabel(_ text: UIText) -> some View {
        Text(text).type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit().fixedSize()
    }

    private var statusLabel: UIText {
        switch turn.status {
        case .working: UIText(.conversationTurnWorking)
        case .completed: UIText(.activityStateCompleted)
        case .failed: UIText(.activityStateFailed)
        case .interrupted: UIText(.activityStateDeclined)
        }
    }
}

/// Imagem gerada pelo agente, visível na conversa sem abrir as ações do turno.
struct GeneratedImageView: View {
    @Environment(AppModel.self) private var model
    let item: ActivityItem
    let session: SessionID

    private func copy() { model.copyGeneratedImage(item, in: session) }
    private func open() { model.openGeneratedImage(item, in: session) }

    var body: some View {
        if let data = item.previewImage, let size = ThumbnailStore.shared.size(of: data) {
            PreviewImage(source: .data(data), size: size, box: CGSize(width: min(480, size.width), height: min(480, size.height)))
                .clipShape(RoundedRectangle(cornerRadius: Size.radiusSurface))
                .accessibilityLabel(item.input.map { UIText(.conversationGeneratedImageNamed(value: $0)) } ?? UIText(.conversationGeneratedImage))
                .imageActions(openLabel: item.input.map { UIText(.conversationOpenImageNamed(value: $0)) } ?? UIText(.conversationOpenImage), open: open,
                              copyLabel: item.input.map { UIText(.conversationCopyImageNamed(value: $0)) } ?? UIText(.conversationCopyImage), copy: copy)
        } else {
            Text(UIText(.activityImagePreviewUnavailable)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
        }
    }
}

extension View {
    /// Clicar na imagem a abre ampliada. Os botões ficam sempre visíveis, ao lado do canto superior para não cobri-la.
    func imageActions(openLabel: UIText, open: @escaping @MainActor () -> Void, copyLabel: UIText, copy: @escaping @MainActor () -> Void) -> some View {
        HStack(alignment: .top, spacing: Size.space1) {
            opensImage(open)
            VStack(spacing: 0) {
                IconButton(symbol: "document.on.document", label: copyLabel, action: copy)
                IconButton(symbol: Self.openImageSymbol, label: openLabel, action: open)
            }
        }
        .contextMenu {
            Button(UIText(.conversationOpenImage), action: open)
            Button(UIText(.conversationCopyImage), action: copy)
        }
    }

    /// Só o clique: teclado e leitor de tela usam o botão "Abrir imagem".
    func opensImage(_ open: @escaping () -> Void) -> some View {
        contentShape(Rectangle()).onTapGesture(perform: open).clickableCursor()
    }

    static var openImageSymbol: String { "arrow.up.left.and.arrow.down.right" }
}

/// Carrega os documentos e imagens do turno fora da thread principal, sempre ligado a uma view concreta.
struct TurnGeneratedFilesLoader: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(LateContent.self) private var late: LateContent?
    let turn: ConversationTurn
    let projection: SessionProjection
    let active: Bool
    @Binding var documents: [GeneratedFile]

    func body(content: Content) -> some View {
        content
            .onChange(of: documents) { late?.turnFilesArrived() }
            .task(id: active ? model.generatedFilesKey(turn, in: projection.id) : nil) {
                guard active, let key = model.generatedFilesKey(turn, in: projection.id) else { return }
                let found = await model.generatedFiles(turn, key: key)
                if !Task.isCancelled, documents != found { documents = found }
            }
    }
}

/// Fechamento de um turno que continuou em outros blocos: arquivos gerados e alterações do turno juntos.
struct ContinuedTurnFooterView: View {
    let turn: ConversationTurn
    let projection: SessionProjection
    @State private var documents: [GeneratedFile] = []

    var body: some View {
        VStack(alignment: .leading, spacing: Size.conversationGap) {
            if !documents.isEmpty { GeneratedFilesView(files: documents) }
            TurnFilesView(turn: turn, projection: projection)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .modifier(TurnGeneratedFilesLoader(turn: turn, projection: projection, active: true, documents: $documents))
    }
}

/// Arquivos gerados no turno, cada um com o botão de copiar para colar no compositor. As imagens aparecem grandes, uma
/// por linha; os demais ficam em cartões compactos depois delas.
struct GeneratedFilesView: View {
    let files: [GeneratedFile]

    var body: some View {
        let others = files.filter { $0.pixelSize == nil }
        VStack(alignment: .leading, spacing: Size.space2) {
            ForEach(files.filter { $0.pixelSize != nil }) { GeneratedFileCard(file: $0) }
            if !others.isEmpty {
                WrappingRow(spacing: Size.space2) {
                    ForEach(others) { GeneratedFileCard(file: $0) }
                }
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText(.conversationGeneratedFiles(filesCount: "\(files.count)")))
        .accessibilityIdentifier("generated-files")
    }
}

private struct GeneratedFileCard: View {
    private static let preview = CGSize(width: 36, height: 36)
    private static let compactWidth: CGFloat = 260
    /// Área da imagem grande: a coluna da conversa, com altura que ainda deixa o texto por perto.
    private static let largeArea = CGSize(width: Size.conversationMaxWidth - Size.space2 * 2, height: 560)
    @Environment(AppModel.self) private var model
    let file: GeneratedFile

    private var symbol: String {
        switch file.fileExtension {
        case "csv", "tsv", "xls", "xlsx", "xlsm", "numbers", "ods": "tablecells"
        case "ppt", "pptx", "key", "odp": "rectangle.on.rectangle"
        case "mp3", "wav", "m4a", "aac", "flac", "ogg", "aiff": "waveform"
        case "mp4", "mov", "m4v", "webm": "film"
        case "zip": "doc.zipper"
        case "tif", "tiff", "bmp", "svg": "photo"
        default: file.isImage ? "photo" : "doc.richtext"
        }
    }

    private func copy() { model.copyGeneratedFile(file) }
    private func open() { model.openGeneratedFile(file) }

    var body: some View {
        let large = file.pixelSize?.fitted(in: Self.largeArea)
        VStack(alignment: .leading, spacing: Size.space2) {
            HStack(spacing: Size.space2) {
                if file.isImage { summary.opensImage(open) } else { summary }
                if file.isImage { IconButton(symbol: Self.openImageSymbol, label: UIText(.conversationOpenImageFile(name: file.name)), action: open) }
                IconButton(symbol: "document.on.document", label: UIText(.conversationCopyFileNamed(name: file.name)), action: copy)
            }
            if let large {
                PreviewImage(source: .file(path: file.path, byteCount: file.byteCount), size: large, box: large)
                    .background(Palette.codeBackground)
                    .clipShape(RoundedRectangle(cornerRadius: Size.radiusControl))
                    .accessibilityLabel(UIText(.conversationImageFile(name: file.name)))
                    .opensImage(open)
            }
        }
        .padding(Size.space2)
        .frame(minWidth: large == nil ? Self.compactWidth : nil,
               maxWidth: max(Self.compactWidth, (large?.width ?? 0) + Size.space2 * 2), alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusSurface).strokeBorder(Palette.componentBorder))
        .help(file.path)
        .contextMenu {
            if file.isImage { Button(UIText(.conversationOpenImage), action: open) }
            Button(UIText(.conversationCopyFile), action: copy)
        }
        .accessibilityElement(children: .contain)
    }

    private var summary: some View {
        HStack(spacing: Size.space2) {
            icon
                .frame(width: Self.preview.width, height: Self.preview.height)
                .background(Palette.codeBackground)
                .clipShape(RoundedRectangle(cornerRadius: Size.radiusControl))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.name).type(Typo.metadata).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle)
                Text(UIText.joined([.verbatim(file.fileExtension.uppercased()), .bytes(file.byteCount)]))
                    .type(Typo.caption).foregroundStyle(Palette.textSecondary).lineLimit(1)
            }
            .accessibilityElement(children: .combine)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private var icon: some View {
        // Com a imagem grande logo abaixo, a miniatura seria repetida.
        if file.isImage, file.pixelSize == nil {
            ThumbnailView(source: .file(path: file.path, byteCount: file.byteCount), box: Self.preview, fills: true) { image in
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill() } else { glyph }
            }
        } else {
            glyph
        }
    }

    private var glyph: some View {
        Image(systemName: symbol).font(.system(size: Size.iconDefault)).foregroundStyle(Palette.textSecondary)
    }
}

/// Arquivo alterado no turno, com a contagem de linhas e o acesso ao diff.
struct TurnFileRow: View {
    @Environment(AppModel.self) private var model
    let file: PatchFile
    var onCopy: (() -> Void)?

    var body: some View {
        HStack(spacing: Size.space2) {
            Image(systemName: "doc").foregroundStyle(Palette.textSecondary).accessibilityHidden(true)
            Text(file.path).lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            Text("+\(file.additions)").foregroundStyle(Palette.success)
            Text("−\(file.deletions)").foregroundStyle(Palette.error)
            Button(UIText(.conversationOpenDiff)) { model.workspaceSheet = .turnDiff(file) }
                .buttonStyle(WSButtonStyle(variant: .link))
                .accessibilityLabel(UIText(.conversationOpenDiffOf(path: file.path)))
            if let onCopy, file.status != .deleted {
                IconButton(symbol: "document.on.document", label: UIText(.conversationCopyFilePath(path: file.path)), size: 24, action: onCopy)
            }
        }
        .type(Typo.metadata)
        .padding(.vertical, Size.space1)
    }
}
