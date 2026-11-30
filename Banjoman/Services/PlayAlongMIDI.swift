import AudioToolbox
import Foundation

/// Why expected notes could not be read from a MIDI file.
enum PlayAlongMIDIError: LocalizedError, Equatable {
    case unreadable(name: String, reason: String)
    case noNotes(name: String)
    case tooLarge(name: String, bytes: Int, limit: Int)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name, let reason):
            return "“\(name)” could not be read as MIDI: \(reason)"
        case .noNotes(let name):
            return "“\(name)” contains no notes to play along with."
        case .tooLarge(let name, let bytes, let limit):
            return "“\(name)” is too large for play-along (\(bytes) bytes; the limit is \(limit))."
        }
    }
}

/// Reads the expected note sequence from a Standard MIDI File.
///
/// This is the scoring counterpart to `MIDIImporter` (which reports summary
/// statistics): every note message becomes one `PlayAlongNote`, with beats
/// converted through the file's own tempo map so the times line up with what
/// `AVMIDIPlayer` actually plays. The sequence is created and disposed inside a
/// call, so no CoreAudio handle escapes.
enum PlayAlongMIDI {

    /// Largest file the play-along reader will load.
    ///
    /// The file is user-selected, so it can be any size at all; a Standard MIDI
    /// File is a few hundred KB. 16 MiB matches `TablatureBuilder.maximumFileSize`
    /// (the other reader of the same files) and keeps an oversized pick from
    /// being walked note-by-note on the main actor.
    static let maximumFileSize = 16 << 20

    static func notes(fileAt url: URL) throws -> [PlayAlongNote] {
        let data: Data
        do {
            data = try readCapped(url)
        } catch let error as PlayAlongMIDIError {
            throw error
        } catch {
            throw PlayAlongMIDIError.unreadable(
                name: url.lastPathComponent,
                reason: error.localizedDescription)
        }
        return try notes(data: data, name: url.lastPathComponent)
    }

    /// Reads the file size-capped and memory-mapped.
    ///
    /// The stat check refuses a huge file before its bytes are touched;
    /// `mappedIfSafe` maps rather than copies the rest; and the post-read count
    /// still guards the case where the metadata was unavailable (symlink,
    /// non-regular file, metadata error) or the file grew between the two.
    private static func readCapped(_ url: URL) throws -> Data {
        let limit = maximumFileSize
        let name = url.lastPathComponent
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > limit {
            throw PlayAlongMIDIError.tooLarge(name: name, bytes: size, limit: limit)
        }
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        guard data.count <= limit else {
            throw PlayAlongMIDIError.tooLarge(name: name, bytes: data.count, limit: limit)
        }
        return data
    }

    static func notes(data: Data, name: String) throws -> [PlayAlongNote] {
        guard data.count <= maximumFileSize else {
            throw PlayAlongMIDIError.tooLarge(
                name: name, bytes: data.count, limit: maximumFileSize)
        }
        var sequence: MusicSequence?
        let created = NewMusicSequence(&sequence)
        guard created == noErr, let sequence else {
            throw PlayAlongMIDIError.unreadable(name: name, reason: "CoreAudio error \(created)")
        }
        defer { DisposeMusicSequence(sequence) }

        // `.anyType`: CoreAudio sniffs the SMF header itself, which also covers
        // RIFF-wrapped (.rmid) variants we may see in the wild. Spelled as the
        // enum case, not `rawValue: 0` force-unwrapped.
        let loaded = MusicSequenceFileLoadData(
            sequence,
            data as CFData,
            .anyType,
            MusicSequenceLoadFlags(rawValue: 0))
        guard loaded == noErr else {
            throw PlayAlongMIDIError.unreadable(name: name, reason: "CoreAudio error \(loaded)")
        }

        let notes = readNotes(from: sequence)
        guard !notes.isEmpty else {
            throw PlayAlongMIDIError.noNotes(name: name)
        }
        return notes
    }

    /// Note events of every music track, in performance order.
    ///
    /// The expected sequence is the union of all non-tempo tracks: a play-along
    /// `.mid` is expected to hold its exercise anywhere in the file, and
    /// `AVMIDIPlayer` plays exactly the same union, so scoring against every
    /// track keeps the expected notes and the audible backing track in step.
    ///
    /// The consequence is that a multi-instrument arrangement is scored against
    /// every part: a lesson file must contain only the part the learner plays
    /// (a single-track export), otherwise notes from other instruments become
    /// expected notes the learner is asked to match. Choosing one track is a
    /// track-picker feature, not a silent heuristic here.
    static func readNotes(from sequence: MusicSequence) -> [PlayAlongNote] {
        var tempoTrack: MusicTrack?
        MusicSequenceGetTempoTrack(sequence, &tempoTrack)

        var trackCount: UInt32 = 0
        MusicSequenceGetTrackCount(sequence, &trackCount)

        var notes: [PlayAlongNote] = []
        for index in 0..<trackCount {
            var track: MusicTrack?
            guard MusicSequenceGetIndTrack(sequence, index, &track) == noErr,
                  let track else { continue }
            if let tempoTrack, track == tempoTrack { continue }
            notes.append(contentsOf: readNotes(from: track, in: sequence))
        }

        return notes.sorted {
            $0.start == $1.start ? $0.midiNote < $1.midiNote : $0.start < $1.start
        }
    }

    private static func readNotes(
        from track: MusicTrack,
        in sequence: MusicSequence
    ) -> [PlayAlongNote] {
        var iterator: MusicEventIterator?
        guard NewMusicEventIterator(track, &iterator) == noErr, let iterator else { return [] }
        defer { DisposeMusicEventIterator(iterator) }

        var notes: [PlayAlongNote] = []
        var hasCurrent = DarwinBoolean(false)
        MusicEventIteratorHasCurrentEvent(iterator, &hasCurrent)
        while hasCurrent.boolValue {
            var beat: MusicTimeStamp = 0
            var type: MusicEventType = 0
            var eventData: UnsafeRawPointer?
            var eventSize: UInt32 = 0
            MusicEventIteratorGetEventInfo(iterator, &beat, &type, &eventData, &eventSize)

            if type == kMusicEventType_MIDINoteMessage, let eventData {
                let message = eventData.assumingMemoryBound(to: MIDINoteMessage.self).pointee
                let start = seconds(forBeat: beat, in: sequence)
                let end = seconds(forBeat: beat + MusicTimeStamp(message.duration), in: sequence)
                notes.append(PlayAlongNote(
                    midiNote: Int(message.note),
                    start: start,
                    duration: max(0, end - start)))
            }

            MusicEventIteratorNextEvent(iterator)
            MusicEventIteratorHasCurrentEvent(iterator, &hasCurrent)
        }
        return notes
    }

    private static func seconds(forBeat beat: MusicTimeStamp, in sequence: MusicSequence) -> TimeInterval {
        var seconds: Float64 = 0
        guard MusicSequenceGetSecondsForBeats(sequence, beat, &seconds) == noErr else { return 0 }
        return max(0, seconds)
    }
}
