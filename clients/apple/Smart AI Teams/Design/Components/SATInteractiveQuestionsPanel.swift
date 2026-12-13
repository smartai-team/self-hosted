import SwiftUI

struct SATInteractiveQuestionsPanel: View {
    @Environment(\.satTheme) private var theme
    @Environment(\.dynamicTypeSize) private var dynamicTypeSize
    let payload: SATInteractiveQuestionsPayload
    var disabled: Bool = false
    var onSubmit: (String, SATInteractiveQuestionsPayload) -> Void

    @State private var answers: [String: SATInteractiveAnswer] = [:]
    @State private var activeIndex = 0

    private var questions: [SATInteractiveQuestion] {
        SATAgentRichContent.renderableQuestions(payload)
    }

    private var activeQuestion: SATInteractiveQuestion? {
        guard !questions.isEmpty else { return nil }
        return questions[min(activeIndex, questions.count - 1)]
    }

    var body: some View {
        let p = theme.palette
        if questions.isEmpty {
            EmptyView()
        } else {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Question \(activeIndex + 1) of \(questions.count)")
                            .font(.satCaption2.weight(.bold))
                            .tracking(0.12)
                            .foregroundStyle(p.textMuted)
                        Text("\(answeredCount) of \(questions.count) answered")
                            .font(.satCaption2)
                            .foregroundStyle(p.textMuted)
                    }
                    .accessibilityElement(children: .combine)
                    .accessibilityLabel("Question \(activeIndex + 1) of \(questions.count). \(answeredCount) answered.")
                    Spacer(minLength: 0)
                    HStack(spacing: 6) {
                        ForEach(Array(questions.enumerated()), id: \.element.id) { index, question in
                            let answered = isAnswered(question.id)
                            Circle()
                                .fill(index == activeIndex ? p.primary : answered ? p.success : p.border.opacity(0.55))
                                .frame(width: index == activeIndex ? 10 : 7, height: index == activeIndex ? 10 : 7)
                                .accessibilityHidden(true)
                                .onTapGesture {
                                    guard !disabled else { return }
                                    SATHaptics.selection()
                                    activeIndex = index
                                }
                        }
                    }
                }

                if let question = activeQuestion {
                    Text(question.prompt)
                        .font(dynamicTypeSize.isAccessibilitySize ? .satHeadline.weight(.semibold) : .satSubheadline.weight(.semibold))
                        .foregroundStyle(p.text)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityAddTraits(.isHeader)

                    VStack(spacing: 8) {
                        ForEach(question.options) { option in
                            optionButton(option, question: question, palette: p)
                        }
                    }

                    if question.allowCustom != false {
                        TextField(question.customLabel ?? "Something else…", text: customBinding(for: question))
                            .font(.satBody)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                    .fill(p.surfaceMuted.opacity(0.85))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .stroke(p.border.opacity(0.35), lineWidth: 1)
                                    )
                            )
                            .disabled(disabled)
                            .accessibilityLabel(question.customLabel ?? "Custom answer")
                    }
                }

                HStack(spacing: 10) {
                    if activeIndex > 0 {
                        SATButton(title: "Back", kind: .secondary) {
                            activeIndex = max(0, activeIndex - 1)
                        }
                        .disabled(disabled)
                    }
                    if activeIndex < questions.count - 1 {
                        SATButton(title: "Next", kind: .primary) {
                            activeIndex = min(questions.count - 1, activeIndex + 1)
                        }
                        .disabled(disabled || !isAnswered(activeQuestion?.id ?? ""))
                    } else {
                        SATButton(title: "Submit all answers", kind: .primary) {
                            let message = SATAgentRichContent.formatInteractiveAnswers(payload, answers: answers)
                            onSubmit(message, payload)
                        }
                        .disabled(disabled || answeredCount < questions.count)
                    }
                }
            }
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [p.primarySoft.opacity(0.55), p.surface.opacity(0.95)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .stroke(p.primary.opacity(0.22), lineWidth: 1)
                    )
            )
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Interactive questions")
        }
    }

    private var answeredCount: Int {
        questions.filter { isAnswered($0.id) }.count
    }

    private func isAnswered(_ questionId: String) -> Bool {
        guard let answer = answers[questionId] else { return false }
        return !answer.optionIds.isEmpty || !answer.custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    @ViewBuilder
    private func optionButton(_ option: SATInteractiveQuestionOption, question: SATInteractiveQuestion, palette p: SATThemePalette) -> some View {
        let selected = answers[question.id]?.optionIds.contains(option.id) == true
        Button {
            SATHaptics.selection()
            toggleOption(option.id, for: question)
        } label: {
            HStack {
                Text(option.label)
                    .font(.satSubheadline.weight(.semibold))
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if selected {
                    Image(systemName: "checkmark.circle.fill")
                }
            }
            .foregroundStyle(selected ? Color.white : p.text)
            .padding(.horizontal, 12)
            .padding(.vertical, 11)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(selected ? AnyShapeStyle(p.primary) : AnyShapeStyle(p.surface.opacity(0.92)))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(selected ? Color.clear : p.border.opacity(0.35), lineWidth: 1)
                    )
            )
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .accessibilityLabel(option.label)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }

    private func toggleOption(_ optionId: String, for question: SATInteractiveQuestion) {
        var answer = answers[question.id] ?? SATInteractiveAnswer()
        if question.isMulti {
            if answer.optionIds.contains(optionId) {
                answer.optionIds.removeAll { $0 == optionId }
            } else {
                answer.optionIds.append(optionId)
            }
        } else {
            answer.optionIds = [optionId]
            answer.custom = ""
        }
        answers[question.id] = answer
    }

    private func customBinding(for question: SATInteractiveQuestion) -> Binding<String> {
        Binding(
            get: { answers[question.id]?.custom ?? "" },
            set: { newValue in
                var answer = answers[question.id] ?? SATInteractiveAnswer()
                answer.custom = newValue
                if question.isMulti == false, !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    answer.optionIds = []
                }
                answers[question.id] = answer
            }
        )
    }
}
