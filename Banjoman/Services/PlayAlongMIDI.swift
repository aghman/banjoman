import AudioToolbox
import Foundation

/// Why expected notes could not be read from a MIDI file.
enum PlayAlongMIDIError: LocalizedError, Equatable {
    case unreadable(name: String, reason: String)
    case noNotes(name: String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name, let reason):
            return "“\(name)” could not be read as MIDI: \(reason)"
        case .noNotes(let name):
            return "“\(name)” contains no notes to play along with."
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

    static func notes(fileAt url: URL) throws -> [PlayAlongNote] {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw PlayAlongMIDIError.unreadable(
                name: url.lastPathComponent,
                reason: error.localizedDescription)
        }
        return try notes(data: data, name: url.lastPathComponent)
    }

    static func notes(data: Data, name: String) throws -> [PlayAlongNote] {
        var sequence: MusicSequence?
        let created = NewMusicSequence(&sequence)
        guard created == noErr, let sequence else {
            throw PlayAlongMIDIError.unreadable(name: name, reason: "CoreAudio error \(created)")
        }
        defer { DisposeMusicSequence(sequence) }

        let loaded = MusicSequenceFileLoadData(
            sequence,
            data as CFData,
            MusicSequenceFileTypeID(rawValue: 0)!,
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
