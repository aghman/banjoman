import Foundation

/// Why a file could not be turned into tablature.
enum TablatureError: LocalizedError, Equatable {
    /// The bytes are not a readable Standard MIDI File.
    case unreadable(name: String, reason: String)
    /// The file is bigger than the tab path will hold in memory.
    case tooLarge(name: String, bytes: Int, limit: Int)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name, let reason):
            return "“\(name)” could not be read as MIDI: \(reason)"
        case .tooLarge(let name, let bytes, let limit):
            return "“\(name)” is too large for tab rendering (\(bytes) bytes; the limit is \(limit))"
        }
    }
}

/// Turns parsed MIDI note events into a fretted `TablatureDocument`
/// (ban-3pc.1).
///
/// A MIDI file is pitch-and-time, not fingering, so building tab means deciding
/// *which string* each note lands on. Two rules shape that choice:
///
///   • Prefer the cheapest position on the neck (low frets, open strings,
///     drone string last) so the tab reads like something a person plays.
///   • Never place two notes that sound at the same moment on one string — a
///     banjo cannot finger them both, so the second-best position wins.
///
/// Notes outside the instrument's range are counted in
/// `unplayableNoteCount` rather than silently dropped or clamped onto a fret
/// that does not exist.
enum TablatureBuilder {

    /// Beats per bar assumed when a file carries no usable tempo.
    static let beatsPerMeasure = 4

    /// Frets the fretboard canvas (ban-3pc.2) and the tab agree on.
    static var maxFret: Int { TablatureFretting.maxFret }

    /// Five strings is the whole instrument: a chord with more simultaneous
    /// notes than strings cannot be fingered, and the extra voices are counted
    /// in `unplayableNoteCount` instead of double-booking a string.
    static let stringCount = TablatureDocument.droneString

    /// Largest file the tab path will read into memory.
    ///
    /// Imports are already size-capped per format by `ImportService`
    /// (`GuitarProParser.maximumFileSize`, `TefParser.maximumFileSize`), but the
    /// tab loader reads `Track.filePath` from disk on its own, so it needs the
    /// same guard: a Standard MIDI File is a few hundred KB, and the 64 MiB
    /// ceiling the Guitar Pro path accepts is far more than this code should
    /// walk note-by-note on the user's behalf.
    static let maximumFileSize = 16 << 20

    /// Plausible BPM range the bar-line spacing will accept from a file.
    ///
    /// The tempo is file data: a MIDI set-tempo event is 3-byte microseconds
    /// per quarter note, so its BPM can legitimately span 60…60,000,000
    /// (usPQN = 1 is the extreme). Nothing downstream may scale per-frame
    /// work by that value — the ban-3pc.1 round-4 security review showed an
    /// unclamped absurd tempo turns `measureMarks` into a 62-million-entry
    /// walk recomputed on the main actor each frame (UI freeze / jetsam from
    /// an imported file). Clamping to a musical range bounds the spacing;
    /// `TablatureDocument.maximumMeasureMarks` bounds the count as well,
    /// because the duration is file data too.
    static let minimumTempo: Double = 20
    static let maximumTempo: Double = 500

    /// Builds tab from note events.
    ///
    /// - Parameters:
    ///   - notes: parsed MIDI notes, any order; they are sorted here.
    ///   - tuning: the banjo tuning to fret against (Open G by default).
    ///   - tempo: beats per minute used for bar lines; non-positive values
    ///     fall back to `MIDIImporter.defaultTempo`, and the result is clamped
    ///     to `minimumTempo…maximumTempo` so file data cannot choose the cost
    ///     of a frame.
    ///   - duration: document length in seconds. When shorter than the last
    ///     note's end, the note end wins so nothing renders off the right edge.
    static func document(
        from notes: [PlayAlongNote],
        tuning: Tuning = .openG,
        tempo: Double = MIDIImporter.defaultTempo,
        duration: TimeInterval = 0
    ) -> TablatureDocument {
        let sorted = notes.sorted {
            $0.start == $1.start ? $0.midiNote < $1.midiNote : $0.start < $1.start
        }
        let rawTempo = tempo > 0 ? tempo : MIDIImporter.defaultTempo
        let safeTempo = min(max(rawTempo, Self.minimumTempo), Self.maximumTempo)
        let secondsPerMeasure = Double(beatsPerMeasure) * 60.0 / safeTempo

        var fretted: [TablatureNote] = []
        fretted.reserveCapacity(sorted.count)
        // Per string, the latest end time placed on it. Notes are handled in
        // ascending start order, so every already-placed note starts at or
        // before the current one; a string is therefore busy exactly when its
        // latest end has not been reached yet. O(1) per candidate instead of a
        // scan, and the max keeps a long early note from ringing past a short
        // later one on the same string.
        var busyUntil: [Int: TimeInterval] = [:]
        var lastEnd: TimeInterval = 0
        var unplayable = 0

        for note in sorted {
            let candidates = TablatureFretting.positions(
                forMIDI: note.midiNote, tuning: tuning, maxFret: maxFret)
            // A string already sounding at this instant cannot take a second
            // note, so walk the candidates by cost until one is free. No
            // candidate means either the pitch is off the instrument or the
            // chord has more voices than the banjo has strings; both are
            // counted rather than printed as a position nobody can play.
            guard let chosen = candidates.first(where: {
                (busyUntil[$0.string] ?? 0) <= note.start
            }) else {
                unplayable += 1
                continue
            }
            let end = note.start + max(0, note.duration)
            busyUntil[chosen.string] = max(busyUntil[chosen.string] ?? 0, end)
            lastEnd = max(lastEnd, end)

            fretted.append(TablatureNote(
                id: fretted.count,
                string: chosen.string,
                fret: chosen.fret,
                midiNote: note.midiNote,
                time: note.start,
                duration: max(0, note.duration)))
        }

        return TablatureDocument(
            tuning: tuning,
            notes: fretted,
            duration: max(duration, lastEnd),
            secondsPerMeasure: secondsPerMeasure,
            unplayableNoteCount: unplayable)
    }
}

extension TablatureDocument {

    /// Tab for a MIDI file on disk, with the read itself size-capped.
    ///
    /// - Throws: `TablatureError.tooLarge` past `TablatureBuilder.maximumFileSize`
    ///   (including a file whose size metadata is unavailable), and
    ///   `TablatureError.unreadable` when the file cannot be opened or read.
    static func midi(fileAt url: URL, tuning: Tuning = .openG) throws -> TablatureDocument {
        let data: Data
        do {
            data = try readCapped(url)
        } catch let error as TablatureError {
            throw error
        } catch {
            throw TablatureError.unreadable(
                name: url.lastPathComponent, reason: error.localizedDescription)
        }
        return try midi(data: data, name: url.lastPathComponent, tuning: tuning)
    }

    /// Reads at most `maximumFileSize + 1` bytes, so a huge file is refused
    /// without ever being fully materialised.
    ///
    /// The cap is applied to the read rather than to a `stat` result because
    /// `resourceValues` can fail (symlink, non-regular file, metadata error) and
    /// because a stat-then-read sequence has a TOCTOU window. A bounded
    /// `FileHandle` read holds regardless of what the filesystem reports, and
    /// the extra byte is what distinguishes "exactly at the limit" from
    /// "past it".
    private static func readCapped(_ url: URL) throws -> Data {
        let limit = TablatureBuilder.maximumFileSize
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let data = try handle.read(upToCount: limit + 1) ?? Data()
        guard data.count <= limit else {
            throw TablatureError.tooLarge(
                name: url.lastPathComponent, bytes: data.count, limit: limit)
        }
        return data
    }

    /// Tab for a parsed MIDI file, using its own tempo and duration.
    ///
    /// This is the entry point the tab view model calls: it keeps the
    /// CoreAudio reading (`PlayAlongMIDI`, `MIDIImporter`) on one side of the
    /// boundary and the fretted result on the other, so no `MusicSequence`
    /// handle reaches the UI.
    ///
    /// The size ceiling is enforced here rather than only at the caller, so
    /// every path that hands this bytes — including a read whose `stat`
    /// metadata was unavailable — is bounded by the same check.
    ///
    /// - Throws: `TablatureError.tooLarge` past `TablatureBuilder.maximumFileSize`,
    ///   `TablatureError.unreadable` when CoreAudio cannot read the bytes, and
    ///   whatever `MIDILoader` throws for an unreadable or note-less file.
    static func midi(
        data: Data,
        name: String = "track.mid",
        tuning: Tuning = .openG
    ) throws -> TablatureDocument {
        guard data.count <= TablatureBuilder.maximumFileSize else {
            throw TablatureError.tooLarge(
                name: name, bytes: data.count, limit: TablatureBuilder.maximumFileSize)
        }
        let loader = try MIDILoader(data: data, name: name)
        return TablatureBuilder.document(
            from: loader.notes,
            tuning: tuning,
            tempo: loader.tempo,
            duration: loader.duration)
    }
}

/// One pass over a MIDI file's playable detail: note events, tempo, duration.
///
/// `PlayAlongMIDI` answers the first, `MIDIImporter` the other two; running
/// both here means the tab builder gets a single consistent value object and
/// the file is read exactly once per call.
struct MIDILoader {
    let notes: [PlayAlongNote]
    let tempo: Double
    let duration: TimeInterval

    init(data: Data, name: String) throws {
        self.notes = try PlayAlongMIDI.notes(data: data, name: name)
        let summary = try MIDIImporter.analyze(data: data, name: name)
        self.tempo = summary.tempo
        self.duration = summary.duration
    }
}
