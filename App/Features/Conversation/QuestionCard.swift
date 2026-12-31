import Domain
import SwiftUI

/// Pergunta do agente com opções. Com uma escolha única, o clique responde; nos outros casos, "Enviar resposta".
struct QuestionCard: View {
    @Environment(AppModel.self) private var model
    let sessionID: SessionID
    let request: QuestionRequest
    @State private var answers: [String: QuestionAnswer] = [:]

    var body: some View {
        let _ = BodyCounter.hit("QuestionCard")
        VStack(alignment: .leading, spacing: Size.space3) {
            Label(UIText(.conversationAgentNeedsDecision), systemImage: "questionmark.bubble.fill")
                .type(Typo.bodyEmphasis).foregroundStyle(Palette.accent)
            if let message = request.message {
                Text(message).type(Typo.body).foregroundStyle(Palette.text).textSelection(.enabled)
            }
            ForEach(request.questions) { question($0) }
            HStack(spacing: Size.space2) {
                if !request.answersOnTap {
                    Button(UIText(.conversationSendAnswer)) { send(.answers(answers)) }
                        .buttonStyle(WSButtonStyle(variant: .primary))
                        .disabled(!request.accepts(.answers(answers)))
                }
                Button(UIText(.conversationDismissQuestion)) { send(.dismissed) }.buttonStyle(WSButtonStyle(variant: .secondary))
            }
        }
        .padding(Size.space4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: Size.radiusCard).fill(Palette.surface))
        .overlay(RoundedRectangle(cornerRadius: Size.radiusCard).strokeBorder(Palette.separator))
        .accessibilityElement(children: .contain)
    }

    private func question(_ question: UserQuestion) -> some View {
        VStack(alignment: .leading, spacing: Size.space2) {
            if let header = question.header, !header.isEmpty {
                Text(header).type(Typo.caption).foregroundStyle(Palette.textSecondary)
            }
            Text(question.isRequired ? .verbatim(question.text) : UIText(.conversationOptionalQuestion(question: question.text)))
                .type(Typo.body).foregroundStyle(Palette.text).textSelection(.enabled)
            ForEach(question.options) { option($0, of: question) }
            // Com resposta em um clique, o texto livre vai pelo compositor.
            if question.textFormat != nil, !request.answersOnTap {
                TextField(question.options.isEmpty ? UIText(.conversationYourAnswer) : UIText(.conversationOtherAnswer), text: written(question))
                    .textFieldStyle(.roundedBorder)
                    .accessibilityLabel(question.options.isEmpty ? .verbatim(question.text) : UIText(.conversationOtherAnswerTo(text: question.text)))
                    .accessibilityIdentifier("question-text-\(question.id)")
            }
        }
        .accessibilityElement(children: .contain)
    }

    private func option(_ option: UserQuestion.Option, of question: UserQuestion) -> some View {
        let isSelected = answers[question.id]?.selected.contains(option.id) == true
        return Button { choose(option, of: question) } label: {
            HStack(alignment: .firstTextBaseline, spacing: Size.space2) {
                if !request.answersOnTap {
                    Image(systemName: question.allowsMultiple ? (isSelected ? "checkmark.square.fill" : "square")
                            : (isSelected ? "largecircle.fill.circle" : "circle"))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(KnownName.option(option)).type(Typo.bodyEmphasis)
                    if let detail = option.detail, !detail.isEmpty {
                        Text(detail).type(Typo.metadata).foregroundStyle(Palette.textSecondary)
                    }
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .padding(.vertical, Size.space2)
        }
        .buttonStyle(WSButtonStyle(variant: .secondary, isSelected: isSelected))
        .accessibilityLabel(KnownName.option(option))
        .accessibilityHint(option.detail ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }

    private func choose(_ option: UserQuestion.Option, of question: UserQuestion) {
        if request.answersOnTap {
            send(.answers([question.id: QuestionAnswer(selected: [option.id])]))
        } else if !question.allowsMultiple {
            answers[question.id] = QuestionAnswer(selected: [option.id])
        } else if let index = answers[question.id]?.selected.firstIndex(of: option.id) {
            answers[question.id]?.selected.remove(at: index)
        } else {
            answers[question.id, default: QuestionAnswer()].selected.append(option.id)
        }
    }

    /// Na escolha única, escrever outra resposta desmarca a opção.
    private func written(_ question: UserQuestion) -> Binding<String> {
        Binding {
            answers[question.id]?.text ?? ""
        } set: { text in
            var answer = answers[question.id] ?? QuestionAnswer()
            guard answer.text != text else { return }
            answer.text = text
            if !question.allowsMultiple, answer.writtenText != nil { answer.selected = [] }
            answers[question.id] = answer
        }
    }

    private func send(_ response: QuestionResponse) {
        Task { await model.sessions.respond(sessionID, question: request, response: response) }
    }
}
