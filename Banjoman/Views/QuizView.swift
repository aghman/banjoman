import SwiftUI

/// The quiz sheet for one lesson (ban-02f.3).
///
/// Renders every question of the lesson's seeded quiz at once, so nothing is
/// hidden behind pagination: boolean questions as True/False choices, numeric
/// questions as a number field, and text questions as a short answer field.
/// Scoring and persistence live on `QuizViewModel`; this view keeps no state of
/// its own (house convention from ban-02f.1), which keeps the answers alive while
/// the sheet is open and makes the retake path a model call.
///
/// The learner can submit once every question is answered. A score at or above
/// 80% completes the lesson (and releases the module gate); below 80% the quiz
/// offers a retake, and the best score so far stays visible either way.
struct QuizView: View {
    let session: QuizViewModel
    var onClose: () -> Void = {}

    var body: some View {
        VStack(spacing: 0) {
            header

            Divider()

            if let result = session.result {
                resultBanner(result)
                Divider()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(session.questions) { question in
                        QuizQuestionRowView(
                            question: question,
                            response: session.response(for: question.id),
                            outcome: session.outcome(for: question.id),
                            onChange: { session.setResponse($0, for: question.id) })
                    }
                }
                .padding(20)
                .frame(maxWidth: 720, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            footer
        }
        .frame(minWidth: 560, minHeight: 520)
        .background(Color(hex: "1E1E1E"))
        .task { await session.loadBestScore() }
        .accessibilityIdentifier("quiz")
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: session.lessonTitle)
                    .font(.headline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .lineLimit(1)
                Text(verbatim: session.summary)
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
            }

            Spacer(minLength: 12)

            if let best = session.bestSummary {
                Label(best, systemImage: session.hasPassedBefore ? "rosette" : "bookmark")
                    .font(.caption.weight(.semibold))
                    .foregroundColor(session.hasPassedBefore ? Color(hex: "4CAF50") : Color(hex: "F5A623"))
                    .accessibilityIdentifier("quiz.bestScore")
            }

            Button {
                onClose()
            } label: {
                Image(systemName: "xmark.circle")
                    .font(.title3)
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "9A9A9A"))
            .keyboardShortcut(.cancelAction)
            .accessibilityLabel("Close quiz")
            .accessibilityIdentifier("quiz.close")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    // MARK: - Result

    private func resultBanner(_ result: QuizScore) -> some View {
        let tint = result.passed ? Color(hex: "4CAF50") : Color(hex: "FFC107")
        return HStack(spacing: 12) {
            Image(systemName: result.passed ? "checkmark.seal.fill" : "arrow.clockwise.circle")
                .font(.title2)
                .foregroundColor(tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: result.summary)
                    .font(.headline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text(verbatim: result.verdict)
                    .font(.caption)
                    .foregroundColor(tint)
            }

            Spacer(minLength: 12)

            if !result.passed {
                Button("Retake") { session.retake() }
                    .buttonStyle(.bordered)
                    .tint(Color(hex: "8B5A2B"))
                    .accessibilityIdentifier("quiz.retake")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(tint.opacity(0.12))
        .accessibilityIdentifier("quiz.result")
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            Text(verbatim: session.answeredSummary)
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
                .accessibilityIdentifier("quiz.answered")

            if let error = session.errorMessage {
                Text(verbatim: error)
                    .font(.caption)
                    .foregroundColor(Color(hex: "F44336"))
                    .lineLimit(2)
                    .frame(maxWidth: 320, alignment: .leading)
                    .accessibilityIdentifier("quiz.error")
            }

            Spacer(minLength: 12)

            if session.result == nil {
                Button {
                    Task { @MainActor in await session.submit() }
                } label: {
                    if session.isSubmitting {
                        HStack(spacing: 6) {
                            ProgressView().controlSize(.small)
                            Text("Saving…")
                        }
                    } else {
                        Text("Submit answers")
                    }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "8B5A2B"))
                .disabled(!session.isReadyToSubmit || session.isSubmitting)
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("quiz.submit")
            } else {
                Button("Done") { onClose() }
                    .buttonStyle(.borderedProminent)
                    .tint(session.didPass ? Color(hex: "4CAF50") : Color(hex: "8B5A2B"))
                    .accessibilityIdentifier("quiz.done")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}

/// One question card: the prompt, the answer control its type calls for, and —
/// once the attempt is submitted — whether the answer was right.
struct QuizQuestionRowView: View {
    let question: QuizQuestion
    let response: String
    /// `nil` before submission, then the verdict for this question.
    let outcome: Bool?
    let onChange: (String) -> Void

    private var isReviewing: Bool { outcome != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(verbatim: "\(question.id + 1).")
                    .font(.callout.weight(.semibold))
                    .foregroundColor(Color(hex: "9A9A9A"))
                Text(verbatim: question.prompt)
                    .font(.callout.weight(.medium))
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                reviewMark
            }

            answerControl

            if isReviewing, outcome == false {
                Text(verbatim: "Answer: \(question.canonicalAnswer)")
                    .font(.caption)
                    .foregroundColor(Color(hex: "F5A623"))
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(hex: "2A2A2A"))
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(question.accessibilityLabel)
        .accessibilityIdentifier("quiz.question.\(question.id)")
    }

    // MARK: - Answer controls

    @ViewBuilder
    private var answerControl: some View {
        if question.isMultipleChoice {
            HStack(spacing: 8) {
                ForEach(question.choices, id: \.self) { choice in
                    choiceButton(choice)
                }
            }
        } else {
            TextField(
                question.placeholder,
                text: Binding(get: { response }, set: onChange))
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 280)
                .disabled(isReviewing)
                .accessibilityIdentifier("quiz.answer.\(question.id)")
        }
    }

    private func choiceButton(_ choice: String) -> some View {
        let isSelected = QuizQuestion.normalized(response) == QuizQuestion.normalized(choice)
        return Button {
            onChange(choice)
        } label: {
            Text(verbatim: choice)
                .font(.callout)
                .frame(minWidth: 72)
                .padding(.vertical, 5)
                .padding(.horizontal, 12)
                .background(
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .fill(isSelected ? Color(hex: "8B5A2B").opacity(0.55) : Color(hex: "1E1E1E"))
                )
                .foregroundColor(isSelected ? Color(hex: "F5A623") : Color(hex: "E6E6E6"))
        }
        .buttonStyle(.plain)
        .disabled(isReviewing)
        .accessibilityIdentifier("quiz.answer.\(question.id).\(QuizQuestion.normalized(choice))")
    }

    // MARK: - Review

    @ViewBuilder
    private var reviewMark: some View {
        switch outcome {
        case .some(true):
            Label("Correct", systemImage: "checkmark.circle.fill")
                .labelStyle(.iconOnly)
                .foregroundColor(Color(hex: "4CAF50"))
                .accessibilityLabel("Correct")
        case .some(false):
            Label("Incorrect", systemImage: "xmark.circle.fill")
                .labelStyle(.iconOnly)
                .foregroundColor(Color(hex: "F44336"))
                .accessibilityLabel("Incorrect")
        case .none:
            EmptyView()
        }
    }
}

#Preview {
    QuizView(session: QuizViewModel(
        quiz: Quiz(
            lessonID: 1,
            lessonTitle: "Parts of the Banjo",
            questions: [
                QuizQuestion(id: 0, prompt: "Which string is the short drone string?",
                             kind: .text, acceptedAnswers: ["5th string"]),
                QuizQuestion(id: 1, prompt: "How many frets does a standard banjo have?",
                             kind: .numeric, acceptedAnswers: ["22"]),
                QuizQuestion(id: 2, prompt: "Does the thumb lead forward rolls?",
                             kind: .boolean, acceptedAnswers: ["True"]),
            ])))
}
