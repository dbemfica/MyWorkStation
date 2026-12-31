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
                               label: UIText(.activityCommandOutput), identifier: "user-command-output", maxHeight: 220, followsEnd: true)
                if item.outputTruncated {
                    Text(UIText(.activityLongOutput)).type(Typo.caption).foregroundStyle(Palette.textSecondary)
                }
            }
            footer(item)
        }
        .padding(Size.space3)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Size.radiusSurface).fill(Palette.rail))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusSurface).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(UIText { [title = item.title, label = item.state.label] text in .activityTerminalCommand(title: title, label: text(label)) })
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
        .help(item.input.map { UIText(.activityFolderNamed(value: $0)) } ?? .verbatim(""))
    }

    private func footer(_ item: ActivityItem) -> some View {
        HStack(spacing: Size.space2) {
            Text(status(item)).type(Typo.caption).foregroundStyle(Palette.textSecondary).monospacedDigit()
            Spacer(minLength: Size.space2)
            if item.state == .running {
                IconButton(symbol: "stop.fill", label: UIText(.activityStopCommand), size: 24) { model.shellCommands.stop(item.id) }
            }
            if !item.output.isEmpty {
                IconButton(symbol: "document.on.document", label: UIText(.activityCopyCommandOutput), size: 24) {
                    model.showToast(model.conversationActions.copyText(item.output))
                }
            }
            Button(UIText(.activityAttachToMessage), systemImage: "paperclip") { model.attachCommand(item.id, to: projection.id) }
                .buttonStyle(WSButtonStyle(variant: .link))
                .help(UIText(.activityAttachToMessageHint))
        }
    }

    private func status(_ item: ActivityItem) -> UIText {
        .joined([item.state.label, item.state == .failed ? item.exitCode.map { UIText(.activityCodeInline(code: "\($0)")) } : nil,
                 item.duration.map(DurationFormat.text)])
    }
}
