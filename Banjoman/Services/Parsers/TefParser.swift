import Foundation

// MARK: - Model

/// Time signature carried by a TablEdit measure.
struct TefTimeSignature: Sendable, Equatable {
    let numerator: Int
    let denominator: Int

    static let common = TefTimeSignature(numerator: 4, denominator: 4)

    /// `"4/4"`.
    var description: String { "\(numerator)/\(denominator)" }
}

/// One instrument lane from a TEF file.
struct TefTrack: Sendable, Equatable {
    /// Instrument name as written in the file, trimmed.
    let name: String
    /// Number of strings the track uses (5 for a banjo).
    let stringCount: Int
    /// Open-string MIDI note numbers in tab string order — 1st string first,
    /// 5th/drone string last — so a 5-string banjo in Open G reads
    /// `[62, 59, 55, 50, 67]`. TablEdit stores each string as
    /// `96 - pitch - capo` (the byte is capo-inflated), so this is the pitch of
    /// the strings as the instrument is actually tuned, with the capo taken
    /// back out.
    let tuning: [Int]
    /// Capo fret; `0` when the track has no capo.
    let capo: Int
    /// General MIDI program number; `105` is a banjo.
    let midiInstrument: Int
    /// TablEdit marks the drum kit with MIDI instrument 96 (TuxGuitar's
    /// `TETrack.getIsPercussion`).
    let isPercussion: Bool

    /// The open strings as note names, e.g. `"D4 B3 G3 D3 G4"`.
    var tuningNotes: String {
        tuning.map(TefTrack.noteName(forMIDI:)).joined(separator: " ")
    }

    /// A tuning preset name from `Tuning.presets` when the open strings match
    /// one exactly (e.g. `"Open G"`), otherwise the note names. Order- and
    /// count-sensitive, like the Guitar Pro reader: a guitar score with the
    /// same pitch set plus a low D is not labelled "Open G".
    var tuningLabel: String {
        guard !tuning.isEmpty else { return "" }
        let pitches = tuning.sorted()
        for preset in Tuning.presets where preset.strings.count == stringCount {
            let presetPitches = preset.strings.compactMap(TefTrack.midiNote(for:))
            guard presetPitches.count == stringCount else { continue }
            if presetPitches.sorted() == pitches { return preset.name }
        }
        return tuningNotes
    }

    /// `"D4"` for MIDI note 62.
    static func noteName(forMIDI midi: Int) -> String {
        let names = ["C", "C#", "D", "D#", "E", "F", "F#", "G", "G#", "A", "A#", "B"]
        let clamped = max(0, min(127, midi))
        let octave = clamped / 12 - 1
        return "\(names[clamped % 12])\(octave)"
    }

    /// MIDI note number for a `Tuning` string (`A4` = 69); `nil` for a note
    /// name this table does not know, so an odd preset cannot be mislabelled
    /// as C.
    private static func midiNote(for string: BanjoString) -> Int? {
        let semitones: [String: Int] = [
            "C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4, "F": 5,
            "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11,
        ]
        guard let base = semitones[string.note.uppercased()] else { return nil }
        return (string.octave + 1) * 12 + base
    }
}

/// One note from the TEF component stream.
struct TefNote: Sendable, Equatable {
    /// Measure the note sits in, `0`-based.
    let measure: Int
    /// Position inside the measure in 1/64 of a whole note (TuxGuitar's
    /// `TEPosition.positionInMeasure`).
    let positionInMeasure: Int
    /// Index into `TefSummary.tracks`.
    let trackIndex: Int
    /// String the note is written on, `0`-based in the file's order (highest
    /// string first).
    let string: Int
    let fret: Int
    /// TablEdit's duration code (`6` quarter, `9` eighth, `12` sixteenth, …).
    let durationCode: Int
    /// Dynamic code, `0` = fff … `7` = ppp.
    let dynamics: Int
    /// The note is tied to its neighbour (TEF attribute bit 5).
    let isTied: Bool
    /// TablEdit grace notes are not separate components: the principal note
    /// carries the flag and the grace's fret/effect live in the same component.
    let isGraceNote: Bool
    /// Fret of the grace note, when `isGraceNote`; `nil` otherwise.
    let graceFret: Int?
    /// Grace-note articulation code (TuxGuitar's `TEComponentNoteGraceNoteEffect`:
    /// 0 none, 1 hammer-on, 2 slide, …), when `isGraceNote`.
    let graceEffect: Int?
    /// Pitch-shift amount, when the component is pitch-shifted; `nil` otherwise.
    let pitchShift: Int?
    /// Sounding MIDI note number: open string + capo + fret. Percussion lanes
    /// are not mapped to drum keys (TuxGuitar's `PERCUSSION_TUNINGS`); their
    /// tuning bytes are recorded as if they were pitches.
    let pitch: Int

    /// Musical name for `durationCode`, e.g. `"eighth"`. Codes 20–30 are the
    /// filler values TuxGuitar's `tef3/TESongParser` documents between the
    /// double-dotted durations (20/23/26/29 sixteenth, 21/24/27/30
    /// sixty-fourth).
    var durationName: String {
        switch durationCode {
        case 0: return "whole"
        case 1: return "dotted half"
        case 2: return "whole triplet"
        case 3: return "half"
        case 4: return "dotted quarter"
        case 5: return "half triplet"
        case 6: return "quarter"
        case 7: return "dotted eighth"
        case 8: return "quarter triplet"
        case 9: return "eighth"
        case 10: return "dotted sixteenth"
        case 11: return "eighth triplet"
        case 12: return "sixteenth"
        case 13: return "dotted thirty-second"
        case 14: return "sixteenth triplet"
        case 15: return "thirty-second"
        case 16: return "dotted sixty-fourth"
        case 17: return "thirty-second triplet"
        case 18: return "sixty-fourth"
        case 19: return "double-dotted half"
        case 22: return "double-dotted quarter"
        case 25: return "double-dotted eighth"
        case 28: return "double-dotted sixteenth"
        case 31: return "dotted whole"
        // Filler codes TablEdit writes between the double-dotted values.
        case 20, 23, 26, 29: return "sixteenth"
        case 21, 24, 27, 30: return "sixty-fourth"
        default: return "unknown"
        }
    }
}

/// Everything `TefParser` extracts from a TablEdit 3 file: the score metadata,
/// the measures, the instrument lanes and every note component.
struct TefSummary: Sendable, Equatable {
    /// `"3"` — the major version checked in the file header.
    let formatVersion: String
    let title: String
    /// Composer/"By" line.
    let artist: String?
    let comments: String?
    /// Initial tempo in beats per minute.
    let tempo: Int
    let measureCount: Int
    /// Time signature of the first measure (later changes are not reported).
    let timeSignature: TefTimeSignature
    let tracks: [TefTrack]
    let notes: [TefNote]

    var noteCount: Int { notes.count }
    var trackNames: [String] { tracks.map(\.name) }

    /// The track whose tuning describes the song on the library row.
    /// Percussion tracks are skipped, like the Guitar Pro reader does.
    var primaryTrack: TefTrack? {
        tracks.first { !$0.isPercussion && !$0.tuning.isEmpty }
            ?? tracks.first { !$0.isPercussion }
            ?? tracks.first
    }

    /// Library metadata for the `songs` row. An empty title in the file falls
    /// back to the file name, like every other format.
    func importMetadata(fileName: String) -> ImportMetadata {
        let fallback = ImportMetadata.from(fileName: fileName)
        let fileTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        let fileArtist = artist?.trimmingCharacters(in: .whitespacesAndNewlines)
        let tuning = primaryTrack.flatMap { $0.isPercussion ? nil : $0.tuningLabel }
        let scoreArtist = fileArtist.flatMap { $0.isEmpty ? nil : $0 }
        return ImportMetadata(
            title: fileTitle.isEmpty ? fallback.title : fileTitle,
            artist: scoreArtist ?? fallback.artist,
            tuning: (tuning?.isEmpty ?? true) ? nil : tuning)
    }
}

/// Why a TablEdit file could not be read. Every case carries a user-facing
/// message: the import sheet shows `localizedDescription` verbatim.
enum TefError: LocalizedError, Equatable {
    /// The file could not be read from disk.
    case unreadable(name: String, reason: String)
    /// The bytes are not a TablEdit file.
    case notTablEdit(name: String)
    /// A TablEdit file from a major version this parser does not read.
    case unsupportedVersion(name: String, version: String)
    /// A TablEdit 2 file — the older layout, which has no version header.
    case tablEditVersionTwo(name: String)
    /// The header says TablEdit 3 but the rest of the file is truncated or
    /// inconsistent.
    case malformed(name: String, detail: String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name, let reason):
            return "“\(name)” could not be read: \(reason)"
        case .notTablEdit(let name):
            return "“\(name)” is not a TablEdit (.tef) file."
        case .unsupportedVersion(let name, let version):
            return "“\(name)” is a TablEdit \(version) file; Banjoman reads TablEdit 3 (.tef) files."
        case .tablEditVersionTwo(let name):
            return "“\(name)” is a TablEdit 2 file; open it in TablEdit and save it again to upgrade it to TablEdit 3."
        case .malformed(let name, let detail):
            return "“\(name)” could not be read as TablEdit 3: \(detail)"
        }
    }
}

// MARK: - Parser

/// Reads a TablEdit 3 binary file (`.tef`).
///
/// The layout is the one TuxGuitar's `tef3/TEInputStream` reads — a 256-byte
/// header with a `"tbed"` signature at offset 56, length-prefixed metadata
/// strings, a measures section, one fixed-size block per instrument lane, page
/// metadata, then a stream of 12-byte components (notes, rests, chord marks,
/// tempo changes, …) closed by a `0xFFFFFFFF` footer. All integers are
/// little-endian.
///
/// The format is detected from content, not the extension: a `.tef` file that
/// is actually empty, text, a TablEdit 2 file or a damage/truncated TablEdit 3
/// file fails with a named `TefError` rather than producing an empty summary,
/// and every read is bounds-checked so crafted bytes cannot trap.
enum TefParser {

    /// Parses the file at `url`.
    /// - Throws: a `TefError` naming the problem.
    static func analyze(fileAt url: URL) throws -> TefSummary {
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > Self.maximumFileSize {
            throw TefError.malformed(
                name: url.lastPathComponent,
                detail: "the file is too large (\(size) bytes; the limit is \(Self.maximumFileSize))")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw TefError.unreadable(
                name: url.lastPathComponent,
                reason: ReadFailureText.describe(error, url: url))
        }
        return try analyze(data: data, name: url.lastPathComponent)
    }

    /// Parses `data`; `name` only labels errors (the file name shown to the user).
    /// - Throws: a `TefError` naming the problem.
    static func analyze(data: Data, name: String) throws -> TefSummary {
        guard data.count <= Self.maximumFileSize else {
            throw TefError.malformed(
                name: name,
                detail: "the file is too large (\(data.count) bytes; the limit is \(Self.maximumFileSize))")
        }
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else {
            throw TefError.malformed(name: name, detail: "the file is empty")
        }

        // Every version-3 header check happens before anything is trusted, so
        // a TablEdit 2 file (which starts with its 200-byte text block and has
        // no signature) is reported as what it is instead of as garbage.
        guard bytes.count >= 256 else {
            if Self.looksLikeTablEditTwo(bytes) {
                throw TefError.tablEditVersionTwo(name: name)
            }
            if Self.hasSignature(bytes) {
                throw TefError.malformed(
                    name: name,
                    detail: "the header is truncated (\(bytes.count) of 256 bytes)")
            }
            throw TefError.notTablEdit(name: name)
        }
        let majorVersion = try Self.validateHeader(bytes, name: name)

        var reader = Reader(bytes: bytes, name: name)
        _ = try reader.take(256)                 // header, already validated

        let tempo = Self.shortValue(bytes, at: 6)
        guard (1...1000).contains(tempo) else {
            throw TefError.malformed(name: name, detail: "implausible tempo \(tempo)")
        }
        let hasTextEvents = Self.intValue(bytes, at: 84) != 0
        let hasChords = Self.intValue(bytes, at: 88) != 0
        let hasReadingList = Self.intValue(bytes, at: 128) != 0
        let hasUrl = Self.intValue(bytes, at: 132) != 0
        let hasCopyright = Self.intValue(bytes, at: 140) != 0

        // Score metadata.
        let title = try reader.shortString()
        let author = try reader.shortString()
        let comments = try reader.shortString()
        _ = try reader.shortString()             // notes/comments block
        if hasUrl { _ = try reader.shortString() }
        if hasCopyright { _ = try reader.shortString() }
        _ = try reader.shortString()             // lyrics blob
        if hasTextEvents {
            let count = try reader.count("text events", limit: 10_000)
            for _ in 0..<count { _ = try reader.shortString() }
        }

        // Chord diagrams: a fixed-size record each, nothing here uses them.
        if hasChords {
            let size = try reader.count("chord record size", limit: 4096)
            let count = try reader.count("chords", limit: 10_000)
            try reader.skip(size * count)
        }

        // Measures.
        let measureBlockSize = try reader.u16() - 4
        let measureCount = try reader.count("measures", limit: 10_000)
        try reader.skip(4)
        guard measureBlockSize >= 8 else {
            throw TefError.malformed(name: name, detail: "implausible measure size \(measureBlockSize)")
        }
        var timeSignatures: [TefTimeSignature] = []
        timeSignatures.reserveCapacity(measureCount)
        for _ in 0..<measureCount {
            var measure = try reader.block(measureBlockSize)
            _ = try measure.u8()                 // flags
            _ = try measure.u8()
            _ = try measure.u8()                 // key signature
            _ = try measure.u8()
            let denominator = try measure.u8()
            let numerator = try measure.u8()
            guard (1...64).contains(numerator), (1...64).contains(denominator) else {
                throw TefError.malformed(
                    name: name,
                    detail: "implausible time signature \(numerator)/\(denominator)")
            }
            timeSignatures.append(TefTimeSignature(numerator: numerator, denominator: denominator))
        }

        // Instrument lanes.
        let trackBlockSize = try reader.u16()
        let trackCount = try reader.count("tracks", limit: 64)
        guard trackCount > 0 else {
            throw TefError.malformed(name: name, detail: "the file has no tracks")
        }
        // A track block holds the lane header (20 bytes), the 12-byte tuning
        // table and at least a NUL for the name.
        guard trackBlockSize >= 32, trackBlockSize <= 4096 else {
            throw TefError.malformed(name: name, detail: "implausible track block size \(trackBlockSize)")
        }
        var tracks: [TefTrack] = []
        tracks.reserveCapacity(trackCount)
        var totalStrings = 0
        for _ in 0..<trackCount {
            tracks.append(try Self.readTrack(&reader, blockSize: trackBlockSize, name: name))
            totalStrings += tracks[tracks.count - 1].stringCount
        }
        guard totalStrings > 0 else {
            throw TefError.malformed(name: name, detail: "the file has no playable strings")
        }

        // Page layout metadata: unused, but sized so the component stream starts
        // at the right offset.
        let printDataLength = try reader.u8()
        _ = try reader.u8()
        try reader.skip(printDataLength)
        try reader.skip(128)                     // first page header
        try reader.skip(128)                     // secondary page header
        if hasReadingList {
            let size = try reader.count("reading list record size", limit: 4096)
            let count = try reader.count("reading list entries", limit: 10_000)
            try reader.skip(size * count)
        }

        // Components: 12 bytes each, ending with a 4-byte footer. Measure ends
        // are precomputed so locating a note is a binary search, not a scan.
        let measureEnds = Self.measureEnds(timeSignatures, totalStrings: totalStrings)
        var notes: [TefNote] = []
        while reader.remaining > Self.footerSize {
            let component = try reader.block(Self.componentSize)
            if let note = Self.readNote(
                component,
                tracks: tracks,
                measureEnds: measureEnds,
                totalStrings: totalStrings) {
                guard notes.count < Self.maximumNotes else {
                    throw TefError.malformed(
                        name: name,
                        detail: "the file has more than \(Self.maximumNotes) notes")
                }
                notes.append(note)
            }
        }
        guard reader.remaining == Self.footerSize else {
            throw TefError.malformed(
                name: name,
                detail: "unexpected \(reader.remaining) bytes before the footer")
        }
        let footer = try reader.i32()
        guard footer == -1 else {
            throw TefError.malformed(
                name: name,
                detail: "unexpected footer 0x\(String(UInt32(bitPattern: Int32(footer)), radix: 16))")
        }

        return TefSummary(
            formatVersion: "\(majorVersion)",
            title: title,
            artist: Self.optional(author),
            comments: Self.optional(comments),
            tempo: tempo,
            measureCount: measureCount,
            timeSignature: timeSignatures.first ?? .common,
            tracks: tracks,
            notes: notes)
    }

    // MARK: - Sections

    /// Checks the 256-byte header and returns its major version.
    private static func validateHeader(_ bytes: [UInt8], name: String) throws -> Int {
        guard Self.hasSignature(bytes) else {
            // No "tbed" marker: TablEdit 2 files start with their text block.
            if Self.looksLikeTablEditTwo(bytes) {
                throw TefError.tablEditVersionTwo(name: name)
            }
            throw TefError.notTablEdit(name: name)
        }
        let majorVersion = Int(bytes[3])
        guard majorVersion == 3 else {
            throw TefError.unsupportedVersion(name: name, version: "\(majorVersion)")
        }
        guard bytes[16..<24].allSatisfy({ $0 == 0 }) else {
            throw TefError.malformed(name: name, detail: "header bytes 16–23 are not zero")
        }
        let oldNumber = Self.shortValue(bytes, at: 202)
        guard oldNumber == 4 else {
            throw TefError.malformed(
                name: name,
                detail: "unexpected header value \(oldNumber) at offset 202")
        }
        guard bytes[204] == 4, bytes[205] == 10 else {
            throw TefError.malformed(
                name: name,
                detail: "unsupported header format \(bytes[204]).\(bytes[205]) at offset 204")
        }
        return majorVersion
    }

    private static func readTrack(_ reader: inout Reader, blockSize: Int, name: String) throws -> TefTrack {
        var block = try reader.block(blockSize)
        let stringCount = try block.u8()
        guard (1...12).contains(stringCount) else {
            throw TefError.malformed(name: name, detail: "implausible string count \(stringCount)")
        }
        try block.skip(7)
        let midiInstrument = try block.u8()
        try block.skip(2)
        _ = try block.u8()                       // transposition
        let capo = try block.u8()
        try block.skip(1)
        _ = try block.u8()                       // middle-C offset
        _ = try block.u8()                       // clef / staff flags
        try block.skip(1)
        _ = try block.u8()                       // pan
        _ = try block.u8()                       // volume
        _ = try block.u8()                       // double strings / let ring / flags

        var tuning: [Int] = []
        tuning.reserveCapacity(stringCount)
        for _ in 0..<stringCount {
            // TablEdit stores each string as 96 - pitch - capo.
            let pitch = 96 - (try block.u8()) - Int(capo)
            tuning.append(pitch)
        }
        try block.skip(12 - stringCount)
        let trackName = try block.nullTerminatedString(maxLength: block.remaining)
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return TefTrack(
            name: trackName,
            stringCount: stringCount,
            tuning: tuning.map { max(0, min(127, $0)) },
            capo: Int(capo),
            midiInstrument: midiInstrument,
            isPercussion: midiInstrument == 96)
    }

    /// Decodes one 12-byte component, returning a note when it is a note
    /// component and `nil` for every other type (rests, chord marks, text
    /// events, tempo changes, grace-note metadata, …).
    private static func readNote(
        _ component: Reader,
        tracks: [TefTrack],
        measureEnds: [Int],
        totalStrings: Int
    ) -> TefNote? {
        var c = component
        guard let location = try? c.i32(), let type = try? c.u8() else { return nil }

        // Component types that share the 1...25 range with the fret number
        // (TuxGuitar's switch handles these full byte values before falling
        // through to notes).
        let reserved: Set<Int> = [0x33, 0x35, 0x36, 0x37, 0x38, 0x39, 0x3D, 0x75,
                                  0x78, 0x7D, 0x7E, 0xB6, 0xB7, 0xBD, 0xBE, 0xFD, 0xFE]
        let fret = (type & 0x1f) - 1
        guard !reserved.contains(type), (0...24).contains(fret) else { return nil }

        guard let position = Self.position(
            for: location,
            measureEnds: measureEnds,
            totalStrings: totalStrings,
            tracks: tracks) else { return nil }

        let durationAndDynamic = try? c.u8()
        let duration = (durationAndDynamic ?? 0) & 0x1f
        let dynamics = ((durationAndDynamic ?? 0) >> 5) & 0x07
        guard (try? c.u8()) != nil,          // effect 1 / attributes / alterations
              let pitchShiftAndGrace = try? c.u8(),
              (try? c.u8()) != nil,          // effects 2 and 3
              (try? c.u8()) != nil,          // font preset
              (try? c.u8()) != nil           // fingering / stroke
        else { return nil }
        let attributes = (try? c.u8()) ?? 0

        // Byte 7 is shared: bits 0–2 shift the pitch, bits 0–4 hold the grace
        // note's fret and bits 5–7 its effect (TuxGuitar's readNoteComponent
        // reads all three from this byte).
        let isGraceNote = type & 0x40 != 0
        let isPitchShifted = type & 0x80 != 0
        let graceFret = isGraceNote ? pitchShiftAndGrace & 0x1f : nil
        let graceEffect = isGraceNote ? (pitchShiftAndGrace >> 5) & 0x07 : nil
        let pitchShift = isPitchShifted ? pitchShiftAndGrace & 0x07 : nil

        let track = tracks[position.trackIndex]
        let openString = track.tuning[position.string]
        return TefNote(
            measure: position.measure,
            positionInMeasure: position.positionInMeasure,
            trackIndex: position.trackIndex,
            string: position.string,
            fret: fret,
            durationCode: duration,
            dynamics: dynamics,
            isTied: attributes & 0x20 != 0,
            isGraceNote: isGraceNote,
            graceFret: graceFret,
            graceEffect: graceEffect,
            pitchShift: pitchShift,
            pitch: max(0, min(127, openString + track.capo + fret)))
    }

    /// Cumulative end offset of every measure, in components' location units:
    /// each measure holds `64 × 8 × strings × numerator / denominator`
    /// locations. Built once per file so locating a note is a binary search.
    private static func measureEnds(_ timeSignatures: [TefTimeSignature], totalStrings: Int) -> [Int] {
        var ends: [Int] = []
        ends.reserveCapacity(timeSignatures.count)
        var running = 0
        for signature in timeSignatures {
            running += 64 * totalStrings * 8 * signature.numerator / signature.denominator
            ends.append(running)
        }
        return ends
    }

    /// Maps a component's flat location to measure/position/string/track, the
    /// way `TEPosition.createPositionFromLocation` does: locations run through
    /// measure 1's strings, then measure 2's, and the string index runs across
    /// every track in file order.
    private static func position(
        for location: Int,
        measureEnds: [Int],
        totalStrings: Int,
        tracks: [TefTrack]
    ) -> (measure: Int, positionInMeasure: Int, string: Int, trackIndex: Int)? {
        guard location >= 0, totalStrings > 0, !tracks.isEmpty, !measureEnds.isEmpty else { return nil }

        // First measure whose end the location falls before — a location at or
        // past the end of the last measure belongs to the following measure,
        // which does not exist, so the note is dropped.
        var low = 0
        var high = measureEnds.count
        while low < high {
            let middle = low + (high - low) / 2
            if location < measureEnds[middle] {
                high = middle
            } else {
                low = middle + 1
            }
        }
        guard low < measureEnds.count else { return nil }
        let measure = low
        let measureStart = measure == 0 ? 0 : measureEnds[measure - 1]
        let remaining = location - measureStart

        let stringIndex = (remaining / 8) % totalStrings
        let positionInMeasure = remaining / totalStrings / 8

        var trackIndex = 0
        var string = stringIndex
        for (index, track) in tracks.enumerated() {
            if string - track.stringCount < 0 {
                trackIndex = index
                break
            }
            string -= track.stringCount
        }
        // A string index past the last track (a crafted file) has no lane.
        guard tracks[trackIndex].stringCount > 0, string < tracks[trackIndex].stringCount else {
            return nil
        }
        return (measure, positionInMeasure, string, trackIndex)
    }

    // MARK: - Helpers

    /// TablEdit's magic field at offset 56, stored as a 32-bit value. Builds
    /// disagree on the byte order it lands in: TablEdit-written files carry
    /// `74 62 65 64` ("tbed", what TuxGuitar's reader compares against) while
    /// the TablEdit files in MuseScore's tabledit test corpus carry
    /// `64 65 62 74` ("debt"). Both are real TablEdit 3 output, so both are
    /// accepted — the header fields around it still gate the format.
    private static func hasSignature(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 60 else { return false }
        let signature = Array(bytes[56..<60])
        return signature == [0x74, 0x62, 0x65, 0x64]     // "tbed"
            || signature == [0x64, 0x65, 0x62, 0x74]     // "debt"
    }

    /// TablEdit 2 files have no signature: they start with a 200-byte block of
    /// three NUL-terminated text fields (title, author, transcriber). Only a
    /// file that looks like that block is called a version 2 file; anything
    /// else is simply not a TablEdit file. The block is the whole check, so a
    /// version 2 file cut short after it is still recognised.
    private static func looksLikeTablEditTwo(_ bytes: [UInt8]) -> Bool {
        guard bytes.count >= 200 else { return false }
        let info = bytes[0..<200]
        // Text plus NUL padding only: no control bytes, and at least three NUL
        // separators (three fields, each terminated).
        guard info.allSatisfy({ $0 == 0 || (0x20...0x7E).contains($0) }) else { return false }
        let separators = info.filter { $0 == 0 }.count
        guard separators >= 3 else { return false }
        // A version 3 header leaves bytes 16–23 zero too; the signature check
        // has already failed by the time this runs, so a file with a title in
        // that range is the older layout.
        return info.contains { (0x41...0x7A).contains($0) }
    }

    private static func shortValue(_ bytes: [UInt8], at offset: Int) -> Int {
        Int(bytes[offset]) | Int(bytes[offset + 1]) << 8
    }

    private static func intValue(_ bytes: [UInt8], at offset: Int) -> Int {
        Int(UInt32(bytes[offset]))
            | Int(UInt32(bytes[offset + 1])) << 8
            | Int(UInt32(bytes[offset + 2])) << 16
            | Int(UInt32(bytes[offset + 3])) << 24
    }

    private static func optional(_ string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Largest file the parser will copy out of `Data`. Real TEF scores are
    /// tens of kilobytes; this bounds the cost of a non-TEF file renamed
    /// `.tef`.
    static let maximumFileSize = 8 << 20

    /// Most notes one file may produce. A legitimate song is far under this;
    /// the cap keeps a crafted file from allocating hundreds of megabytes.
    static let maximumNotes = 100_000

    private static let componentSize = 12
    private static let footerSize = 4

    // MARK: - Byte reader

    /// Bounds-checked little-endian reader over the file bytes. Running off the
    /// end is reported as `TefError.malformed` with the byte offset, which is
    /// what a truncated file looks like here.
    private struct Reader {
        let bytes: [UInt8]
        let name: String
        var offset = 0

        var remaining: Int { bytes.count - offset }

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, count <= remaining else {
                throw TefError.malformed(
                    name: name,
                    detail: "unexpected end of file at byte \(offset) (needed \(count) more)")
            }
            defer { offset += count }
            return bytes[offset..<(offset + count)]
        }

        mutating func skip(_ count: Int) throws { _ = try take(count) }

        mutating func u8() throws -> Int { Int(try take(1).first ?? 0) }

        mutating func u16() throws -> Int {
            let raw = try take(2)
            let index = raw.startIndex
            return Int(raw[index]) | Int(raw[index + 1]) << 8
        }

        mutating func i32() throws -> Int {
            let raw = try take(4)
            let index = raw.startIndex
            let value = UInt32(raw[index])
                | UInt32(raw[index + 1]) << 8
                | UInt32(raw[index + 2]) << 16
                | UInt32(raw[index + 3]) << 24
            return Int(Int32(bitPattern: value))
        }

        /// A count or size field. Negative and absurd values are rejected here,
        /// before they reach a loop or an allocation.
        mutating func count(_ label: String, limit: Int) throws -> Int {
            let value = try u16()
            guard value <= limit else {
                throw TefError.malformed(
                    name: name,
                    detail: "implausible \(label) count \(value) at byte \(offset - 2)")
            }
            return value
        }

        /// A fixed-size record, read as its own bounded reader. The outer
        /// reader always advances by `size`, whatever the record contains.
        mutating func block(_ size: Int) throws -> Reader {
            let slice = try take(size)
            return Reader(bytes: [UInt8](slice), name: name)
        }

        /// A 16-bit length followed by that many bytes; decoding stops at a NUL.
        mutating func shortString() throws -> String {
            let length = try u16()
            guard length > 0 else { return "" }
            guard length <= remaining else {
                throw TefError.malformed(
                    name: name,
                    detail: "unexpected end of file at byte \(offset) (string length \(length))")
            }
            return Self.decode(try take(length))
        }

        /// Text up to the next NUL, capped at `maxLength`.
        mutating func nullTerminatedString(maxLength: Int) throws -> String {
            var out: [UInt8] = []
            let limit = max(0, min(maxLength, remaining))
            for _ in 0..<limit {
                let byte = try u8()
                if byte == 0 { break }
                out.append(UInt8(byte))
            }
            return Self.decode(out[...])
        }

        static func decode(_ bytes: ArraySlice<UInt8>) -> String {
            let data = Data(bytes.prefix { $0 != 0 })
            let decoded = String(data: data, encoding: .windowsCP1252)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""
            return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
