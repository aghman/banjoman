import Foundation

// MARK: - Model

/// Time signature carried by a Guitar Pro measure header (4/4 until a header
/// changes it).
struct GuitarProTimeSignature: Sendable, Equatable {
    let numerator: Int
    let denominator: Int

    static let common = GuitarProTimeSignature(numerator: 4, denominator: 4)

    /// `"4/4"`.
    var description: String { "\(numerator)/\(denominator)" }
}

/// One track header from a Guitar Pro file: everything the library needs to
/// name the track and describe its instrument without reading any note data.
struct GuitarProTrack: Sendable, Equatable {
    /// Track name as written in the file, trimmed.
    let name: String
    /// Number of strings the track uses (5 for a banjo).
    let stringCount: Int
    /// Open-string MIDI note numbers in the file's string order, which is
    /// highest-pitched string first (so a 5-string banjo reads
    /// `[D4, B3, G3, D3, G4]` — the 5th drone string comes last).
    let tuning: [Int]
    /// Drum track: `1` in the track flags, or General MIDI's percussion
    /// channel (10 — index 9). Guitar Pro writes both; a score authored with
    /// the drum kit on a non-default channel only carries the channel.
    /// The channel field is stored 1-based on disk (PyGuitarPro reads it as
    /// `readInt() - 1`), so percussion tracks carry `10` in the file.
    let isPercussion: Bool
    /// The track is flagged as a banjo (`0x04` in the track flags).
    let isBanjo: Bool
    let fretCount: Int
    /// Capo fret; `0` when the track has no capo.
    let capo: Int

    /// The open strings as note names, e.g. `"D4 B3 G3 D3 G4"`.
    var tuningNotes: String {
        tuning.map(GuitarProTrack.noteName(forMIDI:)).joined(separator: " ")
    }

    /// A tuning preset name from `Tuning.presets` when the open strings match
    /// one exactly (e.g. `"Open G"`), otherwise the note names.
    ///
    /// The compare is order-insensitive, so the 5th drone string may sit
    /// anywhere in the file's string order, but it is count-sensitive: a
    /// 6-string guitar score on `D B G D G D` (the same pitch set as a 5-string
    /// banjo plus a low D) is not labelled "Open G".
    var tuningLabel: String {
        guard !tuning.isEmpty else { return "" }
        let pitches = tuning.sorted()
        if let preset = Tuning.presets.first(where: { preset in
            preset.strings.count == stringCount
                && preset.strings.map(Self.midiNote(for:)).sorted() == pitches
        }) {
            return preset.name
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

    /// MIDI note number for a `Tuning` string (`A4` = 69).
    private static func midiNote(for string: BanjoString) -> Int {
        let semitones: [String: Int] = [
            "C": 0, "C#": 1, "Db": 1, "D": 2, "D#": 3, "Eb": 3, "E": 4, "F": 5,
            "F#": 6, "Gb": 6, "G": 7, "G#": 8, "Ab": 8, "A": 9, "A#": 10, "Bb": 10, "B": 11,
        ]
        let base = semitones[string.note.uppercased()] ?? 0
        return (string.octave + 1) * 12 + base
    }
}

/// Everything `GuitarProParser` extracts from a Guitar Pro 5 file.
///
/// Only the score information, measure headers and track headers are read —
/// the note/beat data that follows is not decoded (nothing in the library or
/// the player uses it yet), so the summary costs one pass over the header
/// section and stops.
struct GuitarProSummary: Sendable, Equatable {
    /// `"5.00"` or `"5.10"`, as written in the file header.
    let formatVersion: String
    let title: String
    let subtitle: String?
    let artist: String?
    let album: String?
    /// Beats per minute, from the score's tempo field.
    let tempo: Int
    let measureCount: Int
    /// Time signature of the first measure (later changes are not reported).
    let timeSignature: GuitarProTimeSignature
    let tracks: [GuitarProTrack]

    var trackNames: [String] { tracks.map(\.name) }

    /// The track whose tuning describes the song on the library row.
    ///
    /// Percussion tracks are skipped: a score with the drum kit listed first
    /// would otherwise record the kit's MIDI keys ("C2 D2 F#2 …") as the song
    /// tuning. An all-percussion score still falls back to its first track so
    /// the row has a name.
    var primaryTrack: GuitarProTrack? {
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
        // A drum kit's "tuning" is a key map, not a tuning, so it is never
        // written to the library row.
        let tuning = primaryTrack.flatMap { $0.isPercussion ? nil : $0.tuningLabel }
        let scoreArtist = fileArtist.flatMap { $0.isEmpty ? nil : $0 }
        return ImportMetadata(
            title: fileTitle.isEmpty ? fallback.title : fileTitle,
            artist: scoreArtist ?? fallback.artist,
            tuning: (tuning?.isEmpty ?? true) ? nil : tuning)
    }
}

/// Why a Guitar Pro file could not be read.
///
/// Every case is named (no catch-all) and carries a user-facing message: the
/// import sheet shows `localizedDescription` verbatim.
enum GuitarProError: LocalizedError, Equatable {
    /// The file could not be read from disk.
    case unreadable(name: String, reason: String)
    /// The bytes do not start with a Guitar Pro header.
    case notGuitarPro(name: String)
    /// A Guitar Pro file from a version this parser does not read (3, 4, 6+).
    case unsupportedVersion(name: String, version: String)
    /// A Guitar Pro 6 or newer container (`.gpx`, `.gp`).
    case guitarPro6(name: String)
    /// The header says Guitar Pro 5 but the rest of the file is truncated or
    /// inconsistent.
    case malformed(name: String, detail: String)

    var errorDescription: String? {
        switch self {
        case .unreadable(let name, let reason):
            return "“\(name)” could not be read: \(reason)"
        case .notGuitarPro(let name):
            return "“\(name)” is not a Guitar Pro file."
        case .unsupportedVersion(let name, let version):
            return "“\(name)” is a Guitar Pro \(version) file; Banjoman reads Guitar Pro 5 (.gp5) files."
        case .guitarPro6(let name):
            return "“\(name)” is a Guitar Pro 6 or newer file; export it from Guitar Pro as .gp5 and import that."
        case .malformed(let name, let detail):
            return "“\(name)” could not be read as Guitar Pro 5: \(detail)"
        }
    }
}

// MARK: - Parser

/// Reads the header section of a Guitar Pro 5 binary file (`.gp5`).
///
/// The layout is the one implemented by TuxGuitar's `GP5InputStream` and
/// PyGuitarPro's `GP5File`; the field order below follows that reader, not the
/// older published prose specs (which disagree on several padding bytes). All
/// integers are little-endian. Both 5.00 and 5.10 are handled — 5.10 adds an
/// RSE master-effect block, a hide-tempo byte, per-track RSE equaliser and
/// effect names, and shifts the padding around track headers.
///
/// The format is detected from content, not the extension: a `.gp5` file that
/// is actually empty, text or a Guitar Pro 6 container fails with a named
/// `GuitarProError` rather than producing an empty summary.
enum GuitarProParser {

    /// Parses the file at `url`.
    /// - Throws: a `GuitarProError` naming the problem.
    static func analyze(fileAt url: URL) throws -> GuitarProSummary {
        // Size is checked before the file is opened, not just before it is
        // copied out of `Data`.
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize,
           size > Self.maximumFileSize {
            throw GuitarProError.malformed(
                name: url.lastPathComponent,
                detail: "the file is too large (\(size) bytes; the limit is \(Self.maximumFileSize))")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } catch {
            throw GuitarProError.unreadable(
                name: url.lastPathComponent,
                reason: ReadFailureText.describe(error, url: url))
        }
        return try analyze(data: data, name: url.lastPathComponent)
    }

    /// Parses `data`; `name` only labels errors (the file name shown to the user).
    /// - Throws: a `GuitarProError` naming the problem.
    static func analyze(data: Data, name: String) throws -> GuitarProSummary {
        // The format is gated by extension, so any file renamed `.gp5` reaches
        // this point: refuse oversized input before copying it out of `Data`.
        // Real GP5 scores are a few hundred KB at most.
        guard data.count <= Self.maximumFileSize else {
            throw GuitarProError.malformed(
                name: name,
                detail: "the file is too large (\(data.count) bytes; the limit is \(Self.maximumFileSize))")
        }
        let bytes = [UInt8](data)
        guard !bytes.isEmpty else {
            throw GuitarProError.malformed(name: name, detail: "the file is empty")
        }
        if Self.isGuitarPro6OrNewer(bytes) {
            throw GuitarProError.guitarPro6(name: name)
        }
        // The file signature is checked on the bytes that are there, so a
        // short text file is "not Guitar Pro" rather than a truncated GP5.
        // The header itself is a length byte followed by the version string.
        let signature = Array("FICHIER GUITAR".utf8)
        let body = bytes.dropFirst()
        let comparable = min(body.count, signature.count)
        guard body.prefix(comparable).elementsEqual(signature.prefix(comparable)) else {
            throw GuitarProError.notGuitarPro(name: name)
        }

        var reader = Reader(bytes: bytes, name: name)
        let version = try reader.byteSizeString(30)
        guard version.uppercased().hasPrefix("FICHIER GUITAR") else {
            throw GuitarProError.notGuitarPro(name: name)
        }
        let isFiveOne: Bool
        switch Self.versionNumber(in: version) {
        case .some("5.00"): isFiveOne = false
        case .some("5.10"): isFiveOne = true
        case .some(let other):
            throw GuitarProError.unsupportedVersion(name: name, version: other)
        case .none:
            throw GuitarProError.malformed(name: name, detail: "unrecognised version “\(version)”")
        }

        // Score information: title, subtitle, artist, album, words, music,
        // copyright, tabbed by, instructions; then the notice lines.
        let title = try reader.intByteSizeString()
        let subtitle = try reader.intByteSizeString()
        let artist = try reader.intByteSizeString()
        let album = try reader.intByteSizeString()
        for _ in 0..<5 { _ = try reader.intByteSizeString() }
        let noticeLines = try reader.count("notice lines")
        for _ in 0..<noticeLines { _ = try reader.intByteSizeString() }

        // Lyrics: track index, then five (start-measure, line) pairs.
        _ = try reader.i32()
        for _ in 0..<5 {
            _ = try reader.i32()
            _ = try reader.intSizeString()
        }

        // 5.10 RSE master effect: volume, padding, 11 equaliser bytes.
        if isFiveOne {
            _ = try reader.i32()
            _ = try reader.i32()
            try reader.skip(11)
        }

        // Page setup: seven int32s, a header/footer bitmask, ten strings.
        for _ in 0..<7 { _ = try reader.i32() }
        _ = try reader.i16()
        for _ in 0..<10 { _ = try reader.intByteSizeString() }

        // Tempo: display name, then the BPM value. A value outside the musical
        // range means the header is not a real score (or is crafted), so it is
        // refused instead of being written to the library row.
        _ = try reader.intByteSizeString()
        let tempo = try reader.i32()
        guard (1...999).contains(tempo) else {
            throw GuitarProError.malformed(name: name, detail: "implausible tempo \(tempo)")
        }
        if isFiveOne { _ = try reader.u8() }   // "hide tempo"

        // Song key, octave, 64 MIDI channel blocks, 19 direction marks,
        // master reverb.
        _ = try reader.i8()
        _ = try reader.i32()
        try reader.skip(64 * 12)
        try reader.skip(19 * 2)
        _ = try reader.i32()

        let measureCount = try reader.count("measures")
        let trackCount = try reader.count("tracks")
        guard trackCount > 0 else {
            throw GuitarProError.malformed(name: name, detail: "the file has no tracks")
        }

        let timeSignature = try readMeasureHeaders(&reader, count: measureCount)
        let tracks = try readTracks(&reader, count: trackCount, isFiveOne: isFiveOne)

        return GuitarProSummary(
            formatVersion: isFiveOne ? "5.10" : "5.00",
            title: title,
            subtitle: Self.optional(subtitle),
            artist: Self.optional(artist),
            album: Self.optional(album),
            tempo: tempo,
            measureCount: measureCount,
            timeSignature: timeSignature,
            tracks: tracks)
    }

    // MARK: - Sections

    /// Reads the measure headers and returns the first measure's time
    /// signature (headers carry the changes that make up the song).
    private static func readMeasureHeaders(_ reader: inout Reader, count: Int) throws -> GuitarProTimeSignature {
        var timeSignature = GuitarProTimeSignature.common
        var first: GuitarProTimeSignature?
        for index in 0..<count {
            if index > 0 { try reader.skip(1) }          // padding byte between headers
            let flags = try reader.u8()
            var numerator = timeSignature.numerator
            var denominator = timeSignature.denominator
            if flags & 0x01 != 0 { numerator = try reader.i8() }
            if flags & 0x02 != 0 { denominator = max(1, try reader.i8()) }
            timeSignature = GuitarProTimeSignature(numerator: max(1, numerator), denominator: denominator)
            if flags & 0x08 != 0 { _ = try reader.i8() }  // repeat close
            if flags & 0x20 != 0 {                        // marker: name + colour
                _ = try reader.intByteSizeString()
                try reader.skip(4)
            }
            if flags & 0x40 != 0 {                        // key signature change
                _ = try reader.i8()
                _ = try reader.i8()
            }
            if flags & 0x10 != 0 { _ = try reader.u8() }  // alternate ending
            if flags & 0x03 != 0 { try reader.skip(4) }   // beam groups
            if flags & 0x10 == 0 { try reader.skip(1) }   // padding
            _ = try reader.u8()                           // triplet feel
            if first == nil { first = timeSignature }
        }
        return first ?? .common
    }

    private static func readTracks(_ reader: inout Reader, count: Int, isFiveOne: Bool) throws -> [GuitarProTrack] {
        var tracks: [GuitarProTrack] = []
        guard count > 0 else { return tracks }
        for number in 1...count {
            // The first track (and every track in 5.00 files) has a leading
            // padding byte.
            if number == 1 || !isFiveOne { try reader.skip(1) }
            let flags = try reader.u8()
            let name = try reader.byteSizeString(40)
            let stringCount = try reader.count("strings", limit: 64)
            var tuning: [Int] = []
            for stringIndex in 0..<7 {
                let note = try reader.i32()
                if stringIndex < stringCount { tuning.append(note) }
            }
            _ = try reader.i32()                          // MIDI port
            // The channel is stored 1-based on disk (PyGuitarPro decodes it as
            // `readInt() - 1`), so a track on the UI's channel 1 carries `1`.
            // Decoding it here keeps a melodic track on UI channel 9 from
            // being mistaken for the drum kit.
            let midiChannelIndex = try reader.i32() - 1
            _ = try reader.i32()                          // effect channel
            // Display-only instrument geometry: clamp instead of trusting the
            // file, so a crafted header cannot put 4 billion frets on a row.
            let fretCount = min(max(try reader.i32(), 0), 36)
            let capo = min(max(try reader.i32(), 0), 24)
            try reader.skip(4)                            // track colour
            _ = try reader.i16()                          // notation settings
            _ = try reader.u8()                           // auto-accentuation
            _ = try reader.u8()                           // MIDI bank

            // RSE instrument: humanize, three int32s, 12 padding bytes, then
            // instrument / unknown / sound bank / effect number.
            _ = try reader.u8()
            for _ in 0..<3 { _ = try reader.i32() }
            try reader.skip(12)
            for _ in 0..<3 { _ = try reader.i32() }
            if isFiveOne {
                _ = try reader.i32()                      // effect number
                try reader.skip(4)                        // 3-band equaliser + gain
                _ = try reader.intByteSizeString()        // effect name
                _ = try reader.intByteSizeString()        // effect category
            } else {
                _ = try reader.i16()                      // effect number
                try reader.skip(1)
            }

            tracks.append(GuitarProTrack(
                name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                stringCount: stringCount,
                tuning: tuning,
                // Either signal marks a drum track: the flag most files set,
                // or General MIDI channel 10 (index 9), where percussion
                // lives. Guitar Pro addresses 64 channels (4 ports × 16), so
                // the index is compared modulo 16 like the reference reader.
                isPercussion: flags & 0x01 != 0
                    || (midiChannelIndex >= 0 && midiChannelIndex % 16 == 9),
                isBanjo: flags & 0x04 != 0,
                fretCount: fretCount,
                capo: capo))
        }
        return tracks
    }

    // MARK: - Helpers

    /// `"5.10"` from `"FICHIER GUITAR PRO v5.10"`; `nil` when there is no
    /// version suffix.
    private static func versionNumber(in header: String) -> String? {
        guard let marker = header.range(of: " v", options: .caseInsensitive) else { return nil }
        let version = header[marker.upperBound...].trimmingCharacters(in: .whitespaces)
        return version.isEmpty ? nil : version
    }

    /// Guitar Pro 6 keeps its score in a BCFS sector container (`.gpx`), and
    /// Guitar Pro 7+ in a zip (`.gp`). Neither is read here.
    private static func isGuitarPro6OrNewer(_ bytes: [UInt8]) -> Bool {
        let prefixes: [[UInt8]] = [
            Array("BCFZ".utf8), Array("BCFS".utf8), [0x50, 0x4B, 0x03, 0x04],
        ]
        return prefixes.contains { bytes.starts(with: $0) }
    }

    private static func optional(_ string: String) -> String? {
        let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    /// Largest file the parser will copy out of `Data`. Guitar Pro 5 scores are
    /// tiny; this bounds the cost of a non-GP5 file renamed `.gp5`.
    static let maximumFileSize = 64 << 20

    // MARK: - Byte reader

    /// Bounds-checked little-endian reader over the file bytes. Running off
    /// the end is reported as `GuitarProError.malformed` with the byte offset,
    /// which is what a truncated or non-GP5 file looks like here.
    private struct Reader {
        let bytes: [UInt8]
        let name: String
        var offset = 0

        mutating func take(_ count: Int) throws -> ArraySlice<UInt8> {
            guard count >= 0, count <= bytes.count - offset else {
                throw GuitarProError.malformed(
                    name: name,
                    detail: "unexpected end of file at byte \(offset) (needed \(count) more)")
            }
            defer { offset += count }
            return bytes[offset..<(offset + count)]
        }

        mutating func skip(_ count: Int) throws { _ = try take(count) }

        mutating func u8() throws -> Int { Int(try take(1).first ?? 0) }
        mutating func i8() throws -> Int { Int(Int8(bitPattern: UInt8(try u8()))) }

        mutating func i16() throws -> Int {
            let raw = try take(2)
            let value = UInt16(raw[raw.startIndex]) | UInt16(raw[raw.startIndex + 1]) << 8
            return Int(Int16(bitPattern: value))
        }

        mutating func i32() throws -> Int {
            let raw = try take(4)
            let index = raw.startIndex
            let value = UInt32(raw[index])
                | UInt32(raw[index + 1]) << 8
                | UInt32(raw[index + 2]) << 16
                | UInt32(raw[index + 3]) << 24
            // Sign-extended: Guitar Pro stores -1 in "no change" fields, and a
            // crafted 0xFFFFFFFF must not arrive as 4294967295.
            return Int(Int32(bitPattern: value))
        }

        /// A count or size field. Negative and absurd values are rejected here,
        /// before they reach a loop or an allocation.
        mutating func count(_ label: String, limit: Int = 100_000) throws -> Int {
            let value = try i32()
            guard value >= 0, value <= limit else {
                throw GuitarProError.malformed(
                    name: name,
                    detail: "implausible \(label) count \(value) at byte \(offset - 4)")
            }
            return value
        }

        /// A one-byte length followed by exactly `size` bytes (the string,
        /// NUL-padded). The length byte is part of the previous field's size,
        /// which is why `count - 1` is passed in by `intByteSizeString`.
        mutating func byteSizeString(_ size: Int) throws -> String {
            let length = try u8()
            let raw = try take(size)
            let usable = min(length, size)
            return Self.decode(raw.prefix(usable))
        }

        /// An int32 byte count (including the length byte) followed by a
        /// byte-size string — how Guitar Pro stores every name and title.
        mutating func intByteSizeString() throws -> String {
            let total = try count("string length")
            guard total > 0 else { return "" }
            return try byteSizeString(total - 1)
        }

        /// An int32 byte count followed by that many raw bytes (lyric lines).
        mutating func intSizeString() throws -> String {
            let total = try count("string length")
            guard total > 0 else { return "" }
            return Self.decode(try take(total))
        }

        static func decode(_ bytes: ArraySlice<UInt8>) -> String {
            let data = Data(bytes)
            let decoded = String(data: data, encoding: .windowsCP1252)
                ?? String(data: data, encoding: .isoLatin1)
                ?? ""
            return decoded
                .replacingOccurrences(of: "\u{0}", with: "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }
}
