import SwiftUI

/// Practice Log tab of the Lessons hub (ban-02f.4).
///
/// Lists practice sessions newest-first and opens an add/edit modal for
/// duration, notes and the session's linked song or lesson. The list renders
/// `model.sessions`, which follows the database through `ValueObservation`, so a
/// saved entry shows up immediately. Playback time logged when a player closes
/// arrives the same way.
///
/// The view stores no state of its own: the modal is driven by `model.draft`.
struct PracticeLogView: View {
    let model: PracticeLogViewModel

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            content
        }
        .background(Color(hex: "1E1E1E"))
        // `sheet(item:)` needs a binding that can also be set to nil: nil means
        // "no draft", so closing the sheet cancels the edit.
        .sheet(item: Binding(
            get: { model.draft },
            set: { newValue in if newValue == nil { model.cancelEditing() } }
        )) { draft in
            PracticeSessionEditorView(model: model, draft: draft)
        }
        .accessibilityIdentifier("practiceLog.root")
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Practice Log")
                    .font(.title3.weight(.semibold))
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text(summaryLine)
                    .font(.subheadline)
                    .foregroundColor(Color(hex: "9A9A9A"))
            }

            Spacer()

            if let error = model.errorMessage {
                Text(error)
                    .font(.callout)
                    .foregroundColor(Color(hex: "FFC107"))
                    .lineLimit(2)
                    .frame(maxWidth: 320, alignment: .trailing)
            }

            Button {
                model.beginNewSession()
            } label: {
                Label("Add Session", systemImage: "plus")
            }
            .buttonStyle(.borderedProminent)
            .tint(Color(hex: "8B5A2B"))
            .disabled(!model.isAvailable)
            .accessibilityIdentifier("practiceLog.addSession")
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 14)
    }

    private var summaryLine: String {
        guard model.isAvailable else {
            return "Practice store unavailable"
        }
        if model.isLoading {
            return "Loading sessions…"
        }
        let count = model.sessions.count
        let total = PracticeLogViewModel.formattedDuration(seconds: model.totalDurationSeconds)
        let today = PracticeLogViewModel.formattedDuration(seconds: model.durationSeconds())
        let sessionWord = count == 1 ? "session" : "sessions"
        return "\(count) \(sessionWord) · \(total) logged · \(today) today"
    }

    // MARK: - Content

    @ViewBuilder
    private var content: some View {
        if !model.isAvailable {
            message("list.bullet.clipboard",
                    title: "Practice Log unavailable",
                    detail: PracticeLogViewModel.storeMessage)
        } else if model.isLoading {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if model.sessions.isEmpty {
            message("list.bullet.clipboard",
                    title: "No practice logged yet",
                    detail: "Add a session, or play a song — playback time is logged when the player closes.")
                .accessibilityIdentifier("practiceLog.empty")
        } else {
            List {
                ForEach(model.sessions) { session in
                    SessionRow(
                        session: session,
                        subject: model.subject(for: session),
                        entryCount: model.entryCount(forSessionID: session.id),
                        onEdit: { model.beginEditing(session) },
                        onDelete: { delete(session) })
                }
            }
            .listStyle(.inset)
            .scrollContentBackground(.hidden)
            .background(Color(hex: "1E1E1E"))
        }
    }

    private func message(_ symbol: String, title: String, detail: String) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 30))
                // ban-0mv: this glyph anchors the message header, so it takes
                // the accent (8.23:1) instead of wood (2.85:1 on #1E1E1E).
                .foregroundColor(Color(hex: "F5A623"))
            Text(title)
                .font(.headline)
                .foregroundColor(Color(hex: "E6E6E6"))
            Text(detail)
                .font(.callout)
                .foregroundColor(Color(hex: "9A9A9A"))
                .multilineTextAlignment(.center)
                .frame(maxWidth: 420)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(32)
    }

    private func delete(_ session: PractiseSession) {
        guard let id = session.id else { return }
        Task { try? await model.deleteSession(id: id) }
    }
}

// MARK: - Row

/// One session row: date, subject, duration, notes, entry count.
struct SessionRow: View {
    let session: PractiseSession
    let subject: String
    let entryCount: Int
    let onEdit: () -> Void
    let onDelete: () -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(session.date, format: .dateTime.weekday(.abbreviated).month(.abbreviated).day().hour().minute())
                    .font(.callout.weight(.medium))
                    .foregroundColor(Color(hex: "E6E6E6"))
                Text(subject)
                    .font(.subheadline)
                    .foregroundColor(Color(hex: "F5A623"))
                if let notes = session.notes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundColor(Color(hex: "9A9A9A"))
                        .lineLimit(2)
                }
                if entryCount > 0 {
                    Text("\(entryCount) practice \(entryCount == 1 ? "entry" : "entries")")
                        .font(.caption2)
                        .foregroundColor(Color(hex: "9A9A9A"))
                }
            }

            Spacer()

            Text(PracticeLogViewModel.formattedDuration(seconds: session.durationSeconds ?? 0))
                .font(.callout.monospacedDigit())
                .foregroundColor(Color(hex: "E6E6E6"))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(Color(hex: "8B5A2B").opacity(0.25)))
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture(count: 2, perform: onEdit)
        .contextMenu {
            Button("Edit…", action: onEdit)
            Button("Delete", role: .destructive, action: onDelete)
        }
        .accessibilityIdentifier("practiceLog.session.\(session.id ?? -1)")
    }
}

// MARK: - Editor

/// Add/edit modal: date, duration in minutes, notes, linked song or lesson.
///
/// The draft is copied into local `@State` so typing does not write through to
/// the observable model; Save hands the finished draft back to
/// `PracticeLogViewModel.save(_:)`, which writes it and closes the sheet.
struct PracticeSessionEditorView: View {
    let model: PracticeLogViewModel
    let draft: PracticeLogViewModel.SessionDraft

    @State private var date: Date
    @State private var minutes: Int
    @State private var notes: String
    @State private var linkedSongID: Int64?
    @State private var linkedLessonID: Int64?
    @State private var isSaving = false
    @State private var errorText: String?

    @Environment(\.dismiss) private var dismiss

    init(model: PracticeLogViewModel, draft: PracticeLogViewModel.SessionDraft) {
        self.model = model
        self.draft = draft
        _date = State(initialValue: draft.date)
        _minutes = State(initialValue: draft.minutes)
        _notes = State(initialValue: draft.notes)
        _linkedSongID = State(initialValue: draft.linkedSongID)
        _linkedLessonID = State(initialValue: draft.linkedLessonID)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(draft.isEditing ? "Edit Practice Session" : "New Practice Session")
                .font(.title3.weight(.semibold))
                .foregroundColor(Color(hex: "E6E6E6"))

            DatePicker("Date", selection: $date)
                .datePickerStyle(.compact)
                .foregroundColor(Color(hex: "E6E6E6"))

            HStack {
                Text("Duration")
                    .foregroundColor(Color(hex: "9A9A9A"))
                TextField("Minutes", value: $minutes, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 80)
                    .accessibilityIdentifier("practiceLog.editor.minutes")
                Text("minutes")
                    .foregroundColor(Color(hex: "9A9A9A"))
                Spacer()
            }

            VStack(alignment: .leading, spacing: 4) {
                Text("Notes")
                    .foregroundColor(Color(hex: "9A9A9A"))
                TextEditor(text: $notes)
                    .font(.body)
                    .frame(height: 70)
                    .scrollContentBackground(.hidden)
                    .background(Color(hex: "1E1E1E"))
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                    .accessibilityIdentifier("practiceLog.editor.notes")
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("Linked item")
                    .foregroundColor(Color(hex: "9A9A9A"))

                Picker("Song", selection: $linkedSongID) {
                    Text("None").tag(Int64?.none)
                    ForEach(model.songsQuery.value) { song in
                        Text(song.title).tag(song.id)
                    }
                }
                .accessibilityIdentifier("practiceLog.editor.song")

                Picker("Lesson", selection: $linkedLessonID) {
                    Text("None").tag(Int64?.none)
                    ForEach(model.lessonsQuery.value) { lesson in
                        Text("\(lesson.module.capitalized) · \(lesson.title)")
                            .tag(lesson.id)
                    }
                }
                .accessibilityIdentifier("practiceLog.editor.lesson")
            }

            if let errorText {
                Text(errorText)
                    .font(.callout)
                    .foregroundColor(Color(hex: "F44336"))
            }

            HStack {
                Spacer()
                Button("Cancel") {
                    model.cancelEditing()
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)

                Button(isSaving ? "Saving…" : "Save") {
                    save()
                }
                .keyboardShortcut(.defaultAction)
                .disabled(isSaving || minutes < 0)
                .accessibilityIdentifier("practiceLog.editor.save")
            }
        }
        .padding(20)
        .frame(width: 460)
        .background(Color(hex: "2A2A2A"))
        // A session is about one thing at a time.
        .onChange(of: linkedSongID) { _, newValue in
            if newValue != nil { linkedLessonID = nil }
        }
        .onChange(of: linkedLessonID) { _, newValue in
            if newValue != nil { linkedSongID = nil }
        }
    }

    private func save() {
        let draft = PracticeLogViewModel.SessionDraft(
            sessionID: self.draft.sessionID,
            date: date,
            minutes: max(0, minutes),
            notes: notes,
            linkedSongID: linkedSongID,
            linkedLessonID: linkedLessonID)
        isSaving = true
        Task {
            do {
                try await model.save(draft)
                dismiss()
            } catch {
                errorText = error.localizedDescription
            }
            isSaving = false
        }
    }
}

#Preview {
    PracticeLogView(model: PracticeLogViewModel(database: nil))
}
