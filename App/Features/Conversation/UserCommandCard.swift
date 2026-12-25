import SwiftUI
import Domain
import Application

/// Comando que o usuário rodou com `!`. Lê só o seu nó: a saída que chega refaz só este cartão.
struct UserCommandCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.fontPreferences) private var fonts
    let item: ActivityItem
    let timeline: SessionTimeline
    let projection: SessionProjection

    var body: some View {
        let _ = BodyCounter.hit("UserCommandCard")
        let item = timeline.activity(item.id)?.item ?? item
        VStack(alignment: .leading, spacing: Size.space2) {
            header(item)
            if !item.output.isEmpty {
                OutputTextView(text: item.output,
                               style: OutputTextStyle(size: fonts.pointSize(base: Typo.codeBlock.size),
                                                      lineHeight: Typo.codeBlock.lineHeight(for: fonts)),
                               label: "Saída do comando", identifier: "user-command-output", maxHeight: 220, followsEnd: true)
                if item.outputTruncated {
                    Text("Saída longa: só o fim foi guardado.").type(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            footer(item)
        }
        .padding(Size.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Palette.rail))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusSurface).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Comando do terminal: \(item.title), \(item.state.label)")
        .accessibilityIdentifier("user-command")
    }

    private func header(_ item: ActivityItem) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: Size.space2) {
            Image(systemName: "terminal").font(.system(size: Size.iconSmall)).foregroundStyle(Palette.warning).accessibilityHidden(true)
            Text(item.title)
                .type(Typo.codeBlock, monospaced: true)
                .foregroundStyle(Palette.text)
                .lineLimit(4).truncationMode(.middle)
                .textSelection(.enabled)
            Spacer(minLength: Size.space2)
            if item.state == .running {
                ProgressView().controlSize(.mini).accessibilityHidden(true)
            } else {
                StatusGlyph(symbol: item.state.symbol, tone: item.state.tone)
            }
        }
        .help(item.input.map { "Pasta: \($0)" } ?? "")
    }

    private func footer(_ item: ActivityItem) -> some View {
        HStack(spacing: Size.space2) {
            Text(status(item)).type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit()
            Spacer(minLength: Size.space2)
            if item.state == .running {
                IconButton(symbol: "stop.fill", label: "Interromper comando", size: 24) { model.shellCommands.stop(item.id) }
            }
            if !item.output.isEmpty {
                IconButton(symbol: "document.on.document", label: "Copiar saída do comando", size: 24) {
                    model.showToast(model.conversationActions.copyText(item.output))
                }
            }
            Button("Anexar à mensagem", systemImage: "paperclip") { model.attachCommand(item.id, to: projection.id) }
                .buttonStyle(WSButtonStyle(variant: .link))
                .help("Leva o comando e a saída para a próxima mensagem ao agente")
        }
    }

    private func status(_ item: ActivityItem) -> String {
        var parts = [item.state.label]
        if let code = item.exitCode, item.state == .failed { parts.append("código \(code)") }
        if let duration = item.duration { parts.append(DurationFormat.text(duration)) }
        return parts.joined(separator: " · ")
    }
}
