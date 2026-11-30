import SwiftUI

/// Full-size play-along player: MIDI playback, live note/timing accuracy, and
/// the attempt result (ban-02f.6).
///
/// The view renders `PlayAlongViewModel` only — starting, stopping and scoring
/// belong to the model and the service behind it.
struct PlayAlongView: View {
    @State private var model: PlayAlongViewModel
    @Environment(\.dismiss) private var dismiss

    private let midiFile: URL
    private let lessonID: Int64?

    init(
        midiFile: URL,
        lessonID: Int64? = nil,
        database: AppDatabase? = AppDatabase.live
    ) {
        self.midiFile = midiFile
        self.lessonID = lessonID
        _model = State(initialValue: PlayAlongViewModel(database: database))
    }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    scorePanel
                    progressPanel

                    // Fretboard (ban-3pc.2): the expected positions light with
                    // the run. `elapsed` is published by the 120 ms poll, so the
                    // canvas interpolates between samples through the shared
                    // clock — these handlers are its only sync path, and the
                    // hosted tests fail if they are removed.
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Fretboard")
                            .font(.caption)
                            .foregroundColor(Color(hex: "9A9A9A"))
                        FretboardView(fretboard: model.fretboard, isLive: model.isRunning)
                            .frame(height: 150)
                            .onChange(of: model.elapsed) { _, newValue in
                                // rate: 1 is a real coupling: PlayAlongService
                                // runs the MIDI at file tempo with no rate
                                // control, and PlayAlongSnapshot carries no
                                // rate. If a tempo control is added to the
                                // run, thread it through the snapshot and
                                // pass it here — the clock is rate-aware.
                                model.fretboard.sync(to: newValue, isPlaying: model.isRunning,
                                                     rate: 1)
                            }
                            .onAppear {
                                model.fretboard.sync(to: model.elapsed,
                                                     isPlaying: model.isRunning, rate: 1)
                            }
                    }

                    noteStrip
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            Divider()
            footer
        }
        .frame(minWidth: 600, minHeight: 480)
        .background(Color(hex: "1E1E1E"))
        .accessibilityIdentifier("playAlong")
        .task {
            await model.load(midiFile: midiFile, lessonID: lessonID)
        }
        .onDisappear {
            model.cancel()
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Play-Along")
                    .font(.headline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text(verbatim: model.fileName ?? midiFile.lastPathComponent)
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .lineLimit(1)
            }

            Spacer()

            Button("Done") { dismiss() }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier("playAlong.done")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }

    // MARK: - Score

    private var scorePanel: some View {
        HStack(alignment: .top, spacing: 28) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: model.isFinished ? "Result" : "Score")
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
                Text(verbatim: "\(model.score.overallPercent)%")
                    .font(.system(size: 52, weight: .bold, design: .rounded))
                    .foregroundColor(scoreColor)
                    .accessibilityIdentifier("playAlong.overall")
            }

            VStack(alignment: .leading, spacing: 10) {
                metricRow(
                    title: "Note accuracy",
                    value: model.score.noteAccuracy,
                    percent: model.score.noteAccuracyPercent,
                    identifier: "playAlong.noteAccuracy")
                metricRow(
                    title: "Timing",
                    value: model.score.timingAccuracy,
                    percent: model.score.timingAccuracyPercent,
                    identifier: "playAlong.timing")
                Text(verbatim: "\(model.score.matchedNotes) of \(model.score.totalNotes) notes")
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
                    .accessibilityIdentifier("playAlong.matchedNotes")
            }
            .frame(maxWidth: 300, alignment: .leading)

            Spacer(minLength: 0)
        }
    }

    private var scoreColor: Color {
        guard !model.score.isEmpty else { return Color(hex: "9A9A9A") }
        if model.score.overall >= model.passThreshold { return Color(hex: "4CAF50") }
        if model.score.overall >= model.passThreshold / 2 { return Color(hex: "FFC107") }
        return Color(hex: "F44336")
    }

    private func metricRow(
        title: String,
        value: Double,
        percent: Int,
        identifier: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(verbatim: title)
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
                Spacer()
                Text(verbatim: "\(percent)%")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .accessibilityIdentifier(identifier)
            }
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: "2A2A2A"))
                    Capsule()
                        .fill(barColor(value))
                        .frame(width: geometry.size.width * min(max(value, 0), 1))
                }
            }
            .frame(height: 6)
        }
    }

    private func barColor(_ value: Double) -> Color {
        value >= model.passThreshold ? Color(hex: "4CAF50")
            : value > 0 ? Color(hex: "F5A623")
            : Color(hex: "2A2A2A")
    }

    // MARK: - Progress

    private var progressPanel: some View {
        VStack(alignment: .leading, spacing: 6) {
            GeometryReader { geometry in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color(hex: "2A2A2A"))
                    if model.duration > 0 {
                        Capsule()
                            .fill(Color(hex: "8B5A2B"))
                            .frame(width: geometry.size.width
                                   * min(max(model.elapsed / model.duration, 0), 1))
                    }
                }
            }
            .frame(height: 8)

            HStack {
                Text(verbatim: timeLabel(model.elapsed))
                Spacer()
                Text(verbatim: timeLabel(model.duration))
            }
            .font(.caption.monospacedDigit())
            .foregroundColor(Color(hex: "9A9A9A"))
        }
    }

    private func timeLabel(_ seconds: TimeInterval) -> String {
        let total = Int(seconds.rounded())
        return String(format: "%d:%02d", total / 60, total % 60)
    }

    // MARK: - Note strip

    private var noteStrip: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Expected notes")
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))

            if model.isLoading {
                ProgressView().controlSize(.small)
            } else if model.notes.isEmpty {
                Text("No expected notes for this file.")
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(Array(model.notes.enumerated()), id: \.offset) { _, note in
                            Text(verbatim: noteName(note.midiNote))
                                .font(.caption2.monospacedDigit())
                                .padding(.horizontal, 6)
                                .padding(.vertical, 4)
                                .background(pillBackground(for: note))
                                .foregroundColor(Color(hex: "E6E6E6"))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                        }
                    }
                }
                .accessibilityIdentifier("playAlong.noteStrip")
            }
        }
    }

    private func pillBackground(for note: PlayAlongNote) -> Color {
        guard model.isRunning || model.isFinished else { return Color(hex: "2A2A2A") }
        return note.start <= model.elapsed ? Color(hex: "8B5A2B") : Color(hex: "2A2A2A")
    }

    private func noteName(_ midiNote: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let index = ((midiNote % 12) + 12) % 12
        return "\(names[index])\(midiNote / 12 - 1)"
    }

    // MARK: - Footer

    private var footer: some View {
        HStack(spacing: 12) {
            if let error = model.errorMessage {
                Text(verbatim: error)
                    .font(.caption)
                    .foregroundColor(Color(hex: "F44336"))
                    .lineLimit(2)
                    .accessibilityIdentifier("playAlong.error")
            } else if model.isFinished {
                Text(verbatim: model.score.overall >= model.passThreshold
                     ? "Passed — best score saved."
                     : "Keep practising — best score saved.")
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
            } else {
                Text(verbatim: "Pass at \(Int((model.passThreshold * 100).rounded()))%")
                    .font(.caption)
                    .foregroundColor(Color(hex: "9A9A9A"))
            }

            Spacer()

            if model.isRunning {
                Button("Stop") {
                    Task { await model.stop() }
                }
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityIdentifier("playAlong.stop")
            } else {
                Button(model.isFinished ? "Play again" : "Start") {
                    Task { await model.start() }
                }
                .buttonStyle(.borderedProminent)
                .tint(Color(hex: "8B5A2B"))
                .disabled(model.notes.isEmpty || model.isLoading)
                .keyboardShortcut(.space, modifiers: [])
                .accessibilityIdentifier("playAlong.start")
            }
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
    }
}
