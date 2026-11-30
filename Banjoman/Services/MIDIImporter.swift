import AudioToolbox
import Foundation

/// One track inside a parsed MIDI file.
struct MIDITrackSummary: Sendable, Equatable {
    /// The SMF track-name meta event (`0xFF 0x03`), trimmed; `nil` when the
    /// file does not name the track.
    let name: String?
    /// Number of note events (`MIDINoteMessage`) on the track.
    let noteCount: Int
    /// MIDI channel of the first note on the track; `nil` for tracks without
    /// notes (e.g. meta-only tracks).
    let channel: Int?
}

/// Everything the library and the player need to know about a `.mid` file,
/// read through `MusicSequence` (ban-9af.2).
struct MIDISummary: Sendable, Equatable {
    /// Length of the longest track in seconds, using the file's whole tempo
    /// map. Matches `AVMIDIPlayer.duration` for the same file.
    let duration: TimeInterval
    /// Beats per minute at beat 0; 120 when the file carries no tempo event.
    let tempo: Double
    /// Total note events across all music tracks (the tempo track is excluded).
    let noteCount: Int
    /// Track names in file order, skipping unnamed tracks.
    let trackNames: [String]
    /// Per-track detail, in file order, tempo track excluded.
    let tracks: [MIDITrackSummary]
}

/// Why a `.mid` file could not be parsed.
enum MIDIImportError: LocalizedError, Equatable {
    /// The bytes are not a readable Standard MIDI File.
    case unreadable(name: String, reason: String)
    /// The file is past `MIDIImporter.maximumFileSize`.
    case tooLarge(name: String, bytes: Int, limit: Int)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name, let reason):
            return "“\(name)” could not be read as MIDI: \(reason)"
        case .tooLarge(let name, let bytes, let limit):
            return "“\(name)” is too large to import (\(bytes) bytes; the limit is \(limit))."
        }
    }
}

/// Reads a Standard MIDI File with CoreAudio's `MusicSequence` and reports
/// duration, tempo, track names and note count.
///
/// The sequence is created, read and disposed inside a single call, so no
/// CoreAudio handle escapes — the result is a plain `Sendable` value that the
/// import path can keep on a `Song`/`Track`.
///
/// Unnamed tracks are skipped by `trackNames` but still appear in `tracks`;
/// the tempo track reported by `MusicSequenceGetTempoTrack` is not a music
/// track and is excluded from both.
enum MIDIImporter {

    /// Tempo used by CoreAudio when a file has no tempo event.
    static let defaultTempo: Double = 120

    /// Largest `.mid` the importer will load.
    ///
    /// The import is user-initiated on an arbitrary file, and a Standard MIDI
    /// File is a few hundred KB; 16 MiB is the same ceiling the play-along and
    /// tab readers apply to the same bytes.
    static let maximumFileSize = 16 << 20

    /// Parses the file at `url`.
    /// - Throws: `MIDIImportError.unreadable` when the file is missing or not
    ///   a Standard MIDI File, and `MIDIImportError.tooLarge` past
    ///   `maximumFileSize`.
    static func analyze(fileAt url: URL) throws -> MIDISummary {
        let data: Data
        do {
            data = try readCapped(url)
        } catch let error as MIDIImportError {
            throw error
        } catch {
            throw MIDIImportError.unreadable(
                name: url.lastPathComponent,
                reason: error.localizedDescription)
        }
        return try analyze(data: data, name: url.lastPathComponent)
    }

    /// Reads the file size-capped and memory-mapped: the stat check refuses a
    /// huge file before its bytes are touched, `mappedIfSafe` maps the rest,
    /// and the post-read count still guards unavailable metadata or a file that
    /// grew in between.
    private static func readCapped(_ url: URL) throws -> Data {
        let limit = maximumFileSize
        let name = url.lastPathComponent
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > limit {
            throw MIDIImportError.tooLarge(name: name, bytes: size, limit: limit)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= limit else {
            throw MIDIImportError.tooLarge(name: name, bytes: data.count, limit: limit)
        }
        return data
    }

    /// Parses `data`; `name` only labels errors (the file name shown to the user).
    /// - Throws: `MIDIImportError.unreadable` when CoreAudio cannot read the bytes,
    ///   `MIDIImportError.tooLarge` past `maximumFileSize`.
    static func analyze(data: Data, name: String) throws -> MIDISummary {
        guard data.count <= maximumFileSize else {
            throw MIDIImportError.tooLarge(
                name: name, bytes: data.count, limit: maximumFileSize)
        }
        var sequence: MusicSequence?
        let created = NewMusicSequence(&sequence)
        guard created == noErr, let sequence else {
            throw MIDIImportError.unreadable(name: name, reason: Self.describe(created))
        }
        defer { DisposeMusicSequence(sequence) }

        // `.anyType`: CoreAudio sniffs the SMF header itself, which also
        // covers RIFF-wrapped (.rmid) variants we may see in the wild.
        let loaded = MusicSequenceFileLoadData(
            sequence,
            data as CFData,
            .anyType,
            MusicSequenceLoadFlags(rawValue: 0))
        guard loaded == noErr else {
            throw MIDIImportError.unreadable(name: name, reason: Self.describe(loaded))
        }

        var tempoTrack: MusicTrack?
        MusicSequenceGetTempoTrack(sequence, &tempoTrack)
        let tempo = Self.initialTempo(in: tempoTrack) ?? defaultTempo

        var trackCount: UInt32 = 0
        MusicSequenceGetTrackCount(sequence, &trackCount)

        var tracks: [MIDITrackSummary] = []
        var lastBeat: MusicTimeStamp = 0
        for index in 0..<trackCount {
            var track: MusicTrack?
            guard MusicSequenceGetIndTrack(sequence, index, &track) == noErr,
                  let track else { continue }
            // The tempo track is a property of the sequence, not a music track;
            // it can also be returned by GetIndTrack on some files.
            if let tempoTrack, track == tempoTrack { continue }

            let inspection = Self.inspect(track)
            tracks.append(inspection.summary)
            lastBeat = max(lastBeat, inspection.endBeat)
        }

        var seconds: Float64 = 0
        if lastBeat > 0 {
            MusicSequenceGetSecondsForBeats(sequence, lastBeat, &seconds)
        }

        return MIDISummary(
            duration: max(0, seconds),
            tempo: tempo,
            noteCount: tracks.reduce(0) { $0 + $1.noteCount },
            trackNames: tracks.compactMap(\.name),
            tracks: tracks)
    }

    // MARK: - Track inspection

    /// Note count, name and channel of one music track, plus the beat at which
    /// its last note ends. The end beat bridges tracks whose length property
    /// does not include a trailing note's duration.
    private static func inspect(_ track: MusicTrack) -> (summary: MIDITrackSummary, endBeat: MusicTimeStamp) {
        var name: String?
        var noteCount = 0
        var channel: Int?
        var lastNoteEnd: MusicTimeStamp = 0

        var lengthBeats: MusicTimeStamp = 0
        var lengthSize = UInt32(MemoryLayout<MusicTimeStamp>.size)
        let lengthStatus = MusicTrackGetProperty(
            track,
            UInt32(kSequenceTrackProperty_TrackLength),
            &lengthBeats,
            &lengthSize)
        if lengthStatus != noErr { lengthBeats = 0 }

        var iterator: MusicEventIterator?
        if NewMusicEventIterator(track, &iterator) == noErr, let iterator {
            defer { DisposeMusicEventIterator(iterator) }

            var hasCurrent = DarwinBoolean(false)
            MusicEventIteratorHasCurrentEvent(iterator, &hasCurrent)
            while hasCurrent.boolValue {
                var beat: MusicTimeStamp = 0
                var type: MusicEventType = 0
                var eventData: UnsafeRawPointer?
                var eventSize: UInt32 = 0
                MusicEventIteratorGetEventInfo(iterator, &beat, &type, &eventData, &eventSize)

                if type == kMusicEventType_MIDINoteMessage, let eventData {
                    let note = eventData.assumingMemoryBound(to: MIDINoteMessage.self).pointee
                    noteCount += 1
                    if channel == nil { channel = Int(note.channel) }
                    lastNoteEnd = max(lastNoteEnd, beat + MusicTimeStamp(note.duration))
                } else if type == kMusicEventType_Meta, let eventData, eventSize >= Self.metaDataOffset {
                    let meta = eventData.assumingMemoryBound(to: MIDIMetaEvent.self).pointee
                    if meta.metaEventType == Self.trackNameMetaType, name == nil {
                        let available = Int(eventSize) - Self.metaDataOffset
                        let length = min(Int(meta.dataLength), available)
                        let bytes = Data(bytes: eventData.advanced(by: Self.metaDataOffset), count: length)
                        if let decoded = String(data: bytes, encoding: .utf8) {
                            let trimmed = decoded.trimmingCharacters(in: .whitespacesAndNewlines)
                            if !trimmed.isEmpty { name = trimmed }
                        }
                    }
                }

                MusicEventIteratorNextEvent(iterator)
                MusicEventIteratorHasCurrentEvent(iterator, &hasCurrent)
            }
        }

        let summary = MIDITrackSummary(name: name, noteCount: noteCount, channel: channel)
        return (summary, max(lengthBeats, lastNoteEnd))
    }

    /// The tempo at beat 0, from the sequence's tempo track. `nil` when the
    /// file carries no tempo event (CoreAudio then plays at 120 bpm).
    private static func initialTempo(in track: MusicTrack?) -> Double? {
        guard let track else { return nil }

        var iterator: MusicEventIterator?
        guard NewMusicEventIterator(track, &iterator) == noErr, let iterator else { return nil }
        defer { DisposeMusicEventIterator(iterator) }

        var hasCurrent = DarwinBoolean(false)
        MusicEventIteratorHasCurrentEvent(iterator, &hasCurrent)
        while hasCurrent.boolValue {
            var beat: MusicTimeStamp = 0
            var type: MusicEventType = 0
            var eventData: UnsafeRawPointer?
            var eventSize: UInt32 = 0
            MusicEventIteratorGetEventInfo(iterator, &beat, &type, &eventData, &eventSize)

            if type == kMusicEventType_ExtendedTempo, let eventData {
                let bpm = eventData.assumingMemoryBound(to: ExtendedTempoEvent.self).pointee.bpm
                if bpm > 0 { return bpm }
            } else if type == kMusicEventType_Meta,
                      let eventData,
                      eventSize >= Self.metaDataOffset {
                // Fallback for files whose tempo arrives as a raw set-tempo
                // meta event (0xFF 0x51) instead of an ExtendedTempo event.
                let meta = eventData.assumingMemoryBound(to: MIDIMetaEvent.self).pointee
                if meta.metaEventType == Self.setTempoMetaType, meta.dataLength == 3,
                   Int(eventSize) - Self.metaDataOffset >= 3 {
                    let raw = Data(bytes: eventData.advanced(by: Self.metaDataOffset), count: 3)
                    let microseconds = (Int(raw[0]) << 16) | (Int(raw[1]) << 8) | Int(raw[2])
                    if microseconds > 0 { return 60_000_000.0 / Double(microseconds) }
                }
            }

            MusicEventIteratorNextEvent(iterator)
            MusicEventIteratorHasCurrentEvent(iterator, &hasCurrent)
        }
        return nil
    }

    // MARK: - Constants

    /// Offset of `MIDIMetaEvent.data` from the start of the struct
    /// (`metaEventType` + 3 unused bytes + `dataLength: UInt32`).
    private static let metaDataOffset = 8
    private static let trackNameMetaType: UInt8 = 0x03
    private static let setTempoMetaType: UInt8 = 0x51

    /// Numeric OSStatus only: several CoreAudio codes are four-char codes whose
    /// text form is meaningless to a musician.
    private static func describe(_ status: OSStatus) -> String {
        "CoreAudio error \(status)"
    }
}
