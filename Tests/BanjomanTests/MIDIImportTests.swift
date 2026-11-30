import AudioToolbox
import AVFoundation
import XCTest
@testable import Banjoman

/// Covers MIDI import (ban-9af.2): `MusicSequence` parsing of duration, tempo,
/// track names and note count, the `Track` it populates, and the acceptance
/// criterion — an imported `.mid` loads in the existing `PlaybackViewModel`
/// player and reports the right duration.
///
/// Fixtures are written by `MusicSequence` itself, so the tests exercise the
/// same CoreAudio file reader the app uses rather than a hand-rolled encoder.
final class MIDIImportTests: XCTestCase {

    private var database: AppDatabase!
    private var repository: SongRepository!
    private var workspace: URL!
    private var store: LibraryFileStore!

    private let fileManager = FileManager.default

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        repository = SongRepository(database: database)

        workspace = fileManager.temporaryDirectory
            .appendingPathComponent("BanjomanMIDITests-\(UUID().uuidString)", isDirectory: true)
        let documents = workspace.appendingPathComponent("Documents", isDirectory: true)
        try fileManager.createDirectory(at: documents, withIntermediateDirectories: true)
        store = LibraryFileStore(documentsDirectory: documents)
    }

    override func tearDownWithError() throws {
        if let workspace {
            try? fileManager.removeItem(at: workspace)
        }
        database = nil
        repository = nil
        store = nil
    }

    private func makeService() -> ImportService {
        ImportService(repository: repository, fileStore: store, fileManager: fileManager)
    }

    // MARK: - Fixtures

    /// A Standard MIDI File written through `MusicSequence`.
    ///
    /// - Parameters:
    ///   - tempo: beats per minute on the tempo track; `nil` leaves the file
    ///     without a tempo event (CoreAudio plays it at 120 bpm).
    ///   - tracks: per track a name (track-name meta event) and notes as
    ///     `(start beat, duration in beats, MIDI note number)`.
    private func writeMIDIFile(
        named fileName: String,
        tempo: Double? = nil,
        tracks: [(name: String?, notes: [(beat: Double, duration: Double, note: UInt8)])]
    ) throws -> URL {
        var sequence: MusicSequence?
        XCTAssertEqual(NewMusicSequence(&sequence), noErr)
        let sequenceValue = try XCTUnwrap(sequence)
        defer { DisposeMusicSequence(sequenceValue) }

        if let tempo {
            var tempoTrack: MusicTrack?
            XCTAssertEqual(MusicSequenceGetTempoTrack(sequenceValue, &tempoTrack), noErr)
            let track = try XCTUnwrap(tempoTrack)
            XCTAssertEqual(MusicTrackNewExtendedTempoEvent(track, 0, tempo), noErr)
        }

        for source in tracks {
            var trackRef: MusicTrack?
            XCTAssertEqual(MusicSequenceNewTrack(sequenceValue, &trackRef), noErr)
            let track = try XCTUnwrap(trackRef)

            if let name = source.name {
                try addTrackName(name, atBeat: 0, to: track)
            }
            for note in source.notes {
                var message = MIDINoteMessage(
                    channel: 0,
                    note: note.note,
                    velocity: 100,
                    releaseVelocity: 0,
                    duration: Float32(note.duration))
                XCTAssertEqual(MusicTrackNewMIDINoteEvent(track, note.beat, &message), noErr)
            }
        }

        var created: Unmanaged<CFData>?
        XCTAssertEqual(
            MusicSequenceFileCreateData(
                sequenceValue,
                MusicSequenceFileTypeID(rawValue: 0x6D696469)!, // 'midi'
                MusicSequenceFileFlags(rawValue: 1),            // erase existing
                0,
                &created),
            noErr)
        let data = try XCTUnwrap(created).takeRetainedValue() as Data

        let url = workspace.appendingPathComponent(fileName)
        try data.write(to: url)
        return url
    }

    private func addTrackName(_ name: String, atBeat beat: MusicTimeStamp, to track: MusicTrack) throws {
        let bytes = Array(name.utf8)
        let size = MemoryLayout<MIDIMetaEvent>.size - 1 + bytes.count
        let raw = UnsafeMutableRawPointer.allocate(byteCount: size, alignment: 16)
        defer { raw.deallocate() }

        let meta = raw.assumingMemoryBound(to: MIDIMetaEvent.self)
        meta.pointee.metaEventType = 0x03
        meta.pointee.unused1 = 0
        meta.pointee.unused2 = 0
        meta.pointee.unused3 = 0
        meta.pointee.dataLength = UInt32(bytes.count)
        bytes.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress else { return }
            raw.advanced(by: 8).copyMemory(from: base, byteCount: bytes.count)
        }

        XCTAssertEqual(MusicTrackNewMetaEvent(track, beat, meta), noErr)
    }

    // MARK: - Parsing

    func testSummaryReportsDurationTempoTrackNameAndNoteCount() throws {
        // 60 bpm, so beats are seconds: last note ends on beat 5.
        let url = try writeMIDIFile(
            named: "Banjo Tune.mid",
            tempo: 60,
            tracks: [(
                name: "Banjo",
                notes: [(beat: 0, duration: 4, note: 60), (beat: 4, duration: 1, note: 64)])])

        let summary = try MIDIImporter.analyze(fileAt: url)

        XCTAssertEqual(summary.duration, 5.0, accuracy: 0.01)
        XCTAssertEqual(summary.tempo, 60.0, accuracy: 0.01)
        XCTAssertEqual(summary.noteCount, 2)
        XCTAssertEqual(summary.trackNames, ["Banjo"])
        XCTAssertEqual(summary.tracks.count, 1)
        XCTAssertEqual(summary.tracks.first?.noteCount, 2)
        XCTAssertEqual(summary.tracks.first?.channel, 0)
        XCTAssertEqual(summary.tracks.first?.name, "Banjo")
    }

    func testFileWithoutTempoEventPlaysAtTheDefault120BPM() throws {
        let url = try writeMIDIFile(
            named: "No Tempo.mid",
            tempo: nil,
            tracks: [(name: nil, notes: [(beat: 0, duration: 4, note: 60)])])

        let summary = try MIDIImporter.analyze(fileAt: url)

        XCTAssertEqual(summary.tempo, MIDIImporter.defaultTempo)
        XCTAssertEqual(summary.duration, 2.0, accuracy: 0.01) // 4 beats at 120 bpm
        XCTAssertTrue(summary.trackNames.isEmpty, "an unnamed track must not invent a name")
        XCTAssertEqual(summary.tracks.first?.name, nil)
    }

    func testEachTrackKeepsItsOwnNameAndNotes() throws {
        let url = try writeMIDIFile(
            named: "Two Tracks.mid",
            tempo: 120,
            tracks: [
                (name: "Banjo", notes: [(beat: 0, duration: 4, note: 60), (beat: 4, duration: 4, note: 62)]),
                (name: "Backup", notes: [(beat: 0, duration: 8, note: 55)]),
            ])

        let summary = try MIDIImporter.analyze(fileAt: url)

        XCTAssertEqual(summary.trackNames, ["Banjo", "Backup"])
        XCTAssertEqual(summary.tracks.map(\.noteCount), [2, 1])
        XCTAssertEqual(summary.noteCount, 3)
        XCTAssertEqual(summary.duration, 4.0, accuracy: 0.01) // 8 beats at 120 bpm
    }

    func testNonMIDIBytesAreRejectedWithAReadableMessage() throws {
        let url = workspace.appendingPathComponent("Not MIDI.mid")
        try Data("abc".utf8).write(to: url)

        XCTAssertThrowsError(try MIDIImporter.analyze(fileAt: url)) { error in
            guard case MIDIImportError.unreadable(let name, let reason) = error else {
                return XCTFail("expected .unreadable, got \(error)")
            }
            XCTAssertEqual(name, "Not MIDI.mid")
            XCTAssertFalse(reason.isEmpty)
            XCTAssertTrue(error.localizedDescription.contains("Not MIDI.mid"))
        }
    }

    // MARK: - Import + acceptance: the imported file plays and reports its duration

    func testImportedMIDICarriesItsSummaryAndLoadsInAVMIDIPlayer() async throws {
        let source = try writeMIDIFile(
            named: "Banjo Tune.mid",
            tempo: 60,
            tracks: [(name: "Banjo", notes: [(beat: 0, duration: 4, note: 60)])])

        let report = await makeService().importFiles(at: [source])

        XCTAssertEqual(report.failures.count, 0)
        XCTAssertEqual(report.duplicates.count, 0)
        let imported = try XCTUnwrap(report.imported.first)
        let midi = try XCTUnwrap(imported.midi, "a valid .mid must carry its summary")
        XCTAssertEqual(midi.duration, 4.0, accuracy: 0.01)
        XCTAssertEqual(midi.tempo, 60.0, accuracy: 0.01)
        XCTAssertEqual(midi.noteCount, 1)
        XCTAssertEqual(imported.song.title, "Banjo Tune", "the file name still names the row")

        // The stored copy is what the player opens, and it reports the same length.
        let path = try XCTUnwrap(imported.song.filePath)
        let storedURL = store.url(forRelativePath: path)
        let player = try AVMIDIPlayer(contentsOf: storedURL, soundBankURL: nil)
        XCTAssertEqual(player.duration, midi.duration, accuracy: 0.01)
    }

    @MainActor
    func testImportedMIDILoadsInPlaybackViewModelAndReportsDuration() async throws {
        let source = try writeMIDIFile(
            named: "Foggy Mountain Breakdown.mid",
            tempo: 120,
            tracks: [(name: "Banjo", notes: [(beat: 0, duration: 8, note: 60)])])

        let report = await makeService().importFiles(at: [source])
        let imported = try XCTUnwrap(report.imported.first)
        let track = Track(song: imported.song, midi: imported.midi)
        XCTAssertEqual(track.fileType, .midi)
        XCTAssertEqual(track.title, "Foggy Mountain Breakdown")
        XCTAssertEqual(track.duration, imported.midi?.duration)
        XCTAssertEqual(track.noteCount, 1)
        XCTAssertEqual(track.trackNames, ["Banjo"])

        let playback = PlaybackViewModel(documentsDirectory: store.documentsDirectory)
        playback.loadSoundFont()
        await playback.load(track: track)

        XCTAssertNil(playback.errorMessage)
        XCTAssertEqual(playback.state, .stopped)
        XCTAssertEqual(playback.currentTrack, track)
        XCTAssertEqual(playback.duration, imported.midi?.duration ?? -1, accuracy: 0.01,
                       "the player must report the same duration the importer did")

        // Transport runs without error (no audio assertion — CI has no speakers).
        playback.play()
        XCTAssertTrue(playback.state.isPlaying)
        playback.pause()
        XCTAssertTrue(playback.state.isPaused)
        playback.stop()
        XCTAssertEqual(playback.state, .idle)
        XCTAssertEqual(playback.duration, 0)
        XCTAssertNil(playback.errorMessage)
    }

    func testTrackFromSongWithoutMIDIDetailLeavesTheMIDIFieldsEmpty() throws {
        let song = Song(
            title: "Untagged",
            filePath: "Imports/hash.tef",
            fileFormat: "tef",
            tags: "[\"bluegrass\"]")

        let track = Track(song: song)

        XCTAssertEqual(track.fileType, .tef)
        XCTAssertNil(track.duration)
        XCTAssertNil(track.noteCount)
        XCTAssertTrue(track.trackNames.isEmpty)
        XCTAssertEqual(track.tags, ["bluegrass"])
    }
}
