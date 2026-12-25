import SwiftUI
import AppKit
import Domain

/// Conflito em três painéis: as duas versões em cima e o resultado editável embaixo.
struct GitMergeView: View {
    @Environment(AppModel.self) private var model
    let root: String
    let change: GitChange
    @State private var width: CGFloat = 1000
    /// Versão à vista quando não cabem as duas.
    @State private var shownSide = GitMergeSide.current

    private var git: GitController { model.git }
    private var session: GitMergeSession? { git.mergeSession(change, at: root) }
    private var names: GitMergeNames { GitMergeNames(isRebase: git.activeOperation == .rebase) }
    private var isBusy: Bool { git.busy.contains(root) }
    private var fitsBoth: Bool { width >= 560 }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider().overlay(Palette.separator)
            if let session { content(session) }
            else { loading }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: change.id) { await git.openMerge(change, at: root) }
    }

    private var loading: some View {
        ProgressView("Carregando versões").controlSize(.small).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder private func content(_ session: GitMergeSession) -> some View {
        if let failure = session.failure {
            InlineNotice(tone: .error, title: failure, detail: "Resolva o arquivo fora do app e use “Preparar” ou volte aqui.").padding(Size.space3)
            Spacer(minLength: 0)
        } else if session.isDeleted, let conflict = session.conflict {
            GitDeletedConflict(root: root, change: change, conflict: conflict, names: names)
        } else if let document = session.document {
            if session.freeText != nil { editedNotice(session) } else { progress(session) }
            Divider().overlay(Palette.separator)
            GitMergePanes(session: session, document: document, names: names, labels: origins,
                          sides: fitsBoth ? GitMergeSide.allCases : [shownSide])
            Divider().overlay(Palette.separator)
            legend
        } else { loading }
    }

    // MARK: - Cabeçalho

    private var header: some View {
        HStack(spacing: Size.space2) {
            ViewThatFits(in: .horizontal) {
                Text(change.path)
                Text(change.name)
            }
            .font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.text).lineLimit(1).truncationMode(.middle).help(change.path)
            if width >= 520 {
                Text(change.stateName).type(Typo.caption).foregroundStyle(change.stateColor).fixedSize()
                    .padding(.horizontal, 6).frame(height: 18)
                    .background(Capsule().fill(change.stateColor.opacity(0.14)))
            }
            Spacer(minLength: Size.space2)
            if let session, !session.isDeleted {
                Button("Reiniciar") { Task { await git.reloadMerge(change, at: root) } }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle())
                    .help("Lê o arquivo de novo e recomeça as decisões")
                if session.document != nil {
                    Button("Aplicar merge") { Task { await git.applyMerge(change, at: root) } }
                        .clickableCursor()
                        .buttonStyle(GitSmallButtonStyle(color: Palette.accent))
                        .disabled(session.result == nil)
                        .help(session.result == nil ? "Decida todos os trechos antes de aplicar" : "Grava o resultado e prepara o arquivo")
                }
            }
        }
        .disabled(isBusy)
        .padding(.horizontal, Size.space3)
        .frame(height: 40)
    }

    private func progress(_ session: GitMergeSession) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: Size.space2) {
                summary(session)
                Spacer(minLength: Size.space3)
                changesMenu(session)
                ForEach(GitMergeSide.allCases, id: \.self) { side in
                    Button("Aceitar \(names.inline(side))") { session.merge?.accept(side) }.clickableCursor().buttonStyle(GitSmallButtonStyle())
                }
            }
            VStack(alignment: .leading, spacing: Size.space2) {
                summary(session)
                HStack(spacing: Size.space2) {
                    changesMenu(session)
                    Menu {
                        ForEach(GitMergeSide.allCases, id: \.self) { side in Button(names.title(side)) { session.merge?.accept(side) } }
                    } label: { menuLabel("Aceitar tudo") }
                    .clickableCursor()
                    .menuStyle(.button).buttonStyle(GitSmallButtonStyle())
                    Spacer(minLength: 0)
                }
                if !fitsBoth { sidePicker }
            }
        }
        .disabled(isBusy)
        .padding(.horizontal, Size.space3)
        .padding(.vertical, Size.space2)
        .background(session.merge?.isComplete == true ? Palette.successSurface : Palette.errorSurface)
    }

    private func summary(_ session: GitMergeSession) -> some View {
        let total = session.merge?.conflictCount ?? 0, resolved = session.merge?.resolvedConflicts ?? 0, pending = session.merge?.pendingChanges ?? 0
        let isComplete = session.merge?.isComplete == true
        let conflicts = "\(resolved) de \(total) \(total == 1 ? "conflito resolvido" : "conflitos resolvidos")"
        let changes = pending == 0 ? "" : pending == 1 ? " · 1 mudança sem conflito" : " · \(pending) mudanças sem conflito"
        return Label(conflicts + changes, systemImage: isComplete ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
            .type(Typo.metadata).foregroundStyle(isComplete ? Palette.success : Palette.error)
            .lineLimit(1).fixedSize()
    }

    private func changesMenu(_ session: GitMergeSession) -> some View {
        Menu {
            Button("Todas") { session.merge?.applyChanges() }
            ForEach(GitMergeSide.allCases, id: \.self) { side in
                Button("Só de: \(names.title(side))") { session.merge?.applyChanges(from: side) }
            }
        } label: { menuLabel("Aplicar sem conflito") }
        .clickableCursor()
        .menuStyle(.button).buttonStyle(GitSmallButtonStyle())
        .disabled(session.merge?.pendingChanges == 0)
        .help("Aplica as mudanças que só um lado fez")
    }

    private func menuLabel(_ title: String) -> some View {
        HStack(spacing: Size.space1) {
            Text(title)
            Image(systemName: "chevron.down").font(.system(size: 9, weight: .semibold)).accessibilityHidden(true)
        }
    }

    /// De onde vem cada lado. O Git escreve só "HEAD" para a branch atual.
    private var origins: (current: String, incoming: String)? {
        guard var labels = session?.conflict?.working.flatMap(GitConflict.labels) else { return nil }
        if labels.current == "HEAD", !names.isRebase, let branch = git.statuses[root]?.branch { labels.current = "HEAD (\(branch))" }
        return labels
    }

    private var sidePicker: some View {
        HStack(spacing: Size.space1) {
            ForEach(GitMergeSide.allCases, id: \.self) { side in
                GitToolButton(symbol: side == .current ? "person" : "arrow.down.to.line", title: names.title(side), help: "Mostrar \(names.inline(side))",
                              isOn: shownSide == side, showsTitle: true) { shownSide = side }
            }
        }
    }

    private func editedNotice(_ session: GitMergeSession) -> some View {
        let hasMarkers = session.result == nil
        return VStack(alignment: .leading, spacing: Size.space2) {
            InlineNotice(tone: .warning, title: "Este arquivo já foi editado fora do app",
                         detail: hasMarkers ? "O resultado mostra o texto atual, que ainda tem marcadores de conflito. Remova-os para aplicar."
                             : "O resultado mostra o texto atual do arquivo.") {
                Button("Usar versões do Git") { session.startFromGit() }.clickableCursor().buttonStyle(GitSmallButtonStyle())
            }
            if !fitsBoth { sidePicker }
        }
        .padding(Size.space2)
    }

    private var legend: some View {
        HStack(spacing: Size.space3) {
            ForEach([("Adição", Palette.success), ("Alteração", Palette.info), ("Conflito", Palette.error)], id: \.0) { name, color in
                HStack(spacing: Size.space1) {
                    RoundedRectangle(cornerRadius: 2).fill(color).frame(width: 8, height: 8)
                    Text(name)
                }
                .fixedSize()
            }
            Spacer(minLength: 0)
            if width >= 760 { Text("Aplicar os dois lados combina os trechos. O resultado também pode ser editado.").lineLimit(1) }
        }
        .type(Typo.caption)
        .foregroundStyle(Palette.textSecondary)
        .padding(.horizontal, Size.space3)
        .frame(height: 26)
        .background(Palette.sidebar)
    }
}

/// Arquivo que um dos lados excluiu: a escolha é manter ou remover.
private struct GitDeletedConflict: View {
    @Environment(AppModel.self) private var model
    let root: String
    let change: GitChange
    let conflict: GitConflict
    let names: GitMergeNames
    @State private var colored: (source: String, text: AttributedString)?

    /// A cópia em disco pode ter edições; ela vale mais que a versão guardada pelo Git.
    private var kept: String? { conflict.working ?? conflict.current ?? conflict.incoming }

    var body: some View {
        let kept = kept
        VStack(alignment: .leading, spacing: 0) {
            InlineNotice(tone: .warning, title: title, detail: kept == nil ? "Remova o arquivo para concluir." : "Escolha se ele continua no projeto.") {
                HStack(spacing: Size.space2) {
                    Button("Remover arquivo…") {
                        model.git.screen.confirmation = GitConfirmation(root: root, kind: .removeConflict(change, original: conflict.working))
                    }
                    .clickableCursor()
                    .buttonStyle(GitSmallButtonStyle(color: Palette.error))
                    if let kept {
                        Button("Manter arquivo") { Task { await model.git.finishConflict(change, original: conflict.working, result: kept, at: root) } }
                            .clickableCursor()
                            .buttonStyle(GitSmallButtonStyle(color: Palette.accent))
                    }
                }
                .disabled(model.git.busy.contains(root))
            }
            .padding(Size.space3)
            Divider().overlay(Palette.separator)
            if let kept {
                ScrollView([.horizontal, .vertical]) {
                    Text(colored?.source == kept ? colored?.text ?? AttributedString(kept) : AttributedString(kept)).font(.system(size: 12, design: .monospaced)).foregroundStyle(Palette.text)
                        .textSelection(.enabled).padding(Size.space3)
                }
                .defaultScrollAnchor(.topLeading)
                .accessibilityLabel("Conteúdo do arquivo")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .task(id: kept) {
            guard let kept else { return }
            let language = SyntaxHighlighter.language(forPath: change.path)
            let text = await Task.detached(priority: .userInitiated) { SyntaxHighlighter.shared.highlighted(kept, language: language) }.value
            if !Task.isCancelled { colored = text.map { (kept, $0) } }
        }
    }

    private var title: String {
        switch (conflict.current, conflict.incoming) {
        case (nil, nil): "O arquivo foi excluído nos dois lados"
        case (nil, _): "Excluído em “\(names.title(.current))” e mantido em “\(names.title(.incoming))”"
        default: "Excluído em “\(names.title(.incoming))” e mantido em “\(names.title(.current))”"
        }
    }
}
