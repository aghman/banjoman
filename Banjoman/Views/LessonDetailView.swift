import SwiftUI
import UniformTypeIdentifiers

/// One lesson: its seeded markdown, prev/next navigation through the module, and
/// the "Mark complete" action that writes `user_progress` (ban-02f.2).
///
/// The body renders `lessons.content_markdown` through `MarkdownDocument` +
/// `MarkdownContentView`, so what ships is the curriculum text as written — no
/// hand-copied strings. Navigation and completion state live on
/// `LearningViewModel` (not in `@State`) so the lesson stays open when the learner
/// switches to the Tuner and back, exactly like the hub's tabs.
///
/// Marking complete writes through `LearningViewModel.complete(lessonID:)`, which
/// goes to `ProgressRepository`; the observed `user_progress` rows then update the
/// row's checkmark, the module percentage and the 80% gate on their own.
///
/// The footer's quiz button opens `QuizView` (ban-02f.3); the sheet's model is
/// `model.quiz`, so the open attempt survives a SwiftUI re-render. The
/// play-along button (ban-02f.6) opens a `.mid` file and presents
/// `PlayAlongView`; the lesson id rides along so the attempt is persisted.
struct LessonDetailView: View {
    let model: LearningViewModel

    var body: some View {
        Group {
            if let listing = model.selectedListing, let lesson = model.selectedLesson {
                content(listing, lesson: lesson)
            } else {
                unavailable
            }
        }
        .background(Color(hex: "1E1E1E"))
        .accessibilityIdentifier("lessonDetail")
        .sheet(
            isPresented: Binding(
                get: { model.quiz != nil },
                set: { isPresented in if !isPresented { model.closeQuiz() } })
        ) {
            if let session = model.quiz {
                QuizView(session: session) { model.closeQuiz() }
            }
        }
        .fileImporter(
            isPresented: Binding(
                get: { model.isChoosingPlayAlongFile },
                set: { model.setChoosingPlayAlongFile($0) }),
            allowedContentTypes: [.midi]
        ) { result in
            if case .success(let url) = result {
                model.openPlayAlong(fileURL: url)
            }
        }
        .sheet(
            isPresented: Binding(
                get: { model.isPresentingPlayAlong },
                set: { if !$0 { model.closePlayAlong() } })
        ) {
            if let playAlongFile = model.playAlongFile {
                PlayAlongView(midiFile: playAlongFile, lessonID: model.playAlongLessonID)
            }
        }
    }

    // MARK: - Layout

    private func content(_ listing: LessonListing, lesson: Lesson) -> some View {
        let document = MarkdownDocument(markdown: lesson.contentMarkdown ?? "")

        return VStack(spacing: 0) {
            bar(listing)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if showsTitleHeading(document, title: listing.title) {
                        Text(verbatim: listing.title)
                            .font(.title2.weight(.bold))
                            .foregroundColor(Color(hex: "E6E6E6"))
                    }

                    if document.isEmpty {
                        noContent
                    } else {
                        MarkdownContentView(document: document)
                    }
                }
                .padding(24)
                .frame(maxWidth: 780, alignment: .leading)
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            Divider()

            footer(listing)
        }
    }

    // MARK: - Top bar

    private func bar(_ listing: LessonListing) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Button {
                model.backToLessonList()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text(verbatim: model.module(id: listing.moduleID)?.title ?? listing.moduleID)
                }
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "9A9A9A"))
            .keyboardShortcut(.leftArrow, modifiers: .command)
            .accessibilityIdentifier("lessonDetail.back")

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: listing.title)
                    .font(.headline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .lineLimit(1)
                Text(verbatim: listing.positionLabel
                     + (listing.timeLabel.map { " · \($0)" } ?? ""))
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
            }

            Spacer(minLength: 12)

            if let error = model.progressWriteError {
                Text(verbatim: error)
                    .font(.caption)
                    .foregroundColor(Color(hex: "F44336"))
                    .lineLimit(2)
                    .frame(maxWidth: 280, alignment: .trailing)
                    .accessibilityIdentifier("lessonDetail.error")
            }

            Button {
                Task { @MainActor in
                    await model.complete(lessonID: listing.id)
                }
            } label: {
                if model.isSavingProgress {
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        Text("Saving…")
                    }
                } else if listing.isCompleted {
                    Label("Completed", systemImage: "checkmark.seal.fill")
                } else {
                    Text("Mark complete")
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(listing.isCompleted ? Color(hex: "4CAF50") : Color(hex: "8B5A2B"))
            .disabled(listing.isCompleted || model.isSavingProgress)
            .accessibilityIdentifier("lessonDetail.markComplete")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Footer

    private func footer(_ listing: LessonListing) -> some View {
        HStack(spacing: 12) {
            Button {
                model.goToPreviousLesson()
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "chevron.left")
                    Text("Previous")
                }
            }
            .disabled(model.previousListing == nil)
            .keyboardShortcut(.leftArrow, modifiers: .option)
            .accessibilityIdentifier("lessonDetail.previous")

            Button {
                model.goToNextLesson()
            } label: {
                HStack(spacing: 4) {
                    Text("Next")
                    Image(systemName: "chevron.right")
                }
            }
            .disabled(model.nextListing == nil)
            .keyboardShortcut(.rightArrow, modifiers: .option)
            .accessibilityIdentifier("lessonDetail.next")

            Spacer()

            Button {
                model.startQuiz()
            } label: {
                Label(quizButtonTitle, systemImage: "checkmark.circle")
            }
            .disabled(!model.selectedLessonHasQuiz)
            .keyboardShortcut("k", modifiers: [.command, .shift])
            .accessibilityIdentifier("lessonDetail.quiz")

            Button {
                model.choosePlayAlongFile(for: listing.id)
            } label: {
                Label("Start Play-Along", systemImage: "play.circle")
            }
            .accessibilityIdentifier("lessonDetail.playAlong")

            Text("Opens a .mid file and scores your playing")
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(Color(hex: "1E1E1E"))
    }

    /// "Take quiz · 80%" when the lesson has questions, otherwise a disabled
    /// label that explains the lesson has none.
    private var quizButtonTitle: String {
        guard let quiz = model.selectedLessonQuiz else { return "No quiz" }
        return "Take quiz · \(quiz.passPercent)%"
    }

    // MARK: - States

    /// The body's own `# Title` wins; the fallback heading only appears when the
    /// markdown does not open with one, so a lesson is never shown untitled.
    private func showsTitleHeading(_ document: MarkdownDocument, title: String) -> Bool {
        guard case .heading(level: 1, let text)? = document.blocks.first else { return true }
        return MarkdownInline.plainText(text) != title
    }

    private var noContent: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("No lesson text yet")
                .font(.headline)
                .foregroundColor(Color(hex: "E6E6E6"))
            Text("This lesson has no content in the curriculum file.")
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .accessibilityIdentifier("lessonDetail.noContent")
    }

    private var unavailable: some View {
        VStack(spacing: 10) {
            Text("Lesson unavailable")
                .font(.title3.weight(.semibold))
                .foregroundColor(Color(hex: "E6E6E6"))
            Text("That lesson is not in the current module, or the learning store is not open.")
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
                .multilineTextAlignment(.center)
            Button("Back to lessons") {
                model.backToLessonList()
            }
            .buttonStyle(.bordered)
            .tint(Color(hex: "8B5A2B"))
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .accessibilityIdentifier("lessonDetail.unavailable")
    }
}

#Preview {
    LessonDetailView(model: LearningViewModel(database: nil))
}
