import XCTest
@testable import Banjoman

/// Reviewer follow-ups from the ban-02f.6 review (ban-6cd).
///
/// Three things are pinned here: a poll that was already in flight when the
/// user pressed stop must not resurrect the run or regress the score; a manual
/// stop reports the playhead it stopped at; and neither MIDI reader will load a
/// user-selected file past its size ceiling.
final class PlayAlongReviewFollowUpTests: XCTestCase {

    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent(
                "BanjomanPlayAlongReview-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspace {
            try? FileManager.default.removeItem(at: workspace)
        }
        workspace = nil
    }

    // MARK: - Fixtures

    private func line(count: Int = 8, spacing: TimeInterval = 0.5) -> [PlayAlongNote] {
        (0..<count).map {
            PlayAlongNote(midiNote: 60 + $0, start: Double($0) * spacing, duration: 0.25)
        }
    }

    /// The minimal one-note file the playback suites use: one C4 (60), a
    /// quarter note at the default 120 bpm, so 0.5 s long.
    private let midiBytes: [UInt8] = [
        0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
        0x4D, 0x54, 0x72, 0x6B, 0x00, 0x00, 0x00, 0x0C, 0x00, 0x90, 0x3C, 0x40, 0x60, 0x80,
        0x3C, 0x40, 0x00, 0xFF, 0x2F, 0x00,
    ]

    private func writeMIDI(named name: String) throws -> URL {
        let url = workspace.appendingPathComponent(name)
        try Data(midiBytes).write(to: url)
        return url
    }

    /// A sparse file one byte past `maximumFileSize`, so the test costs no disk.
    private func writeOversized(named name: String, bytes: Int) throws -> URL {
        let url = workspace.appendingPathComponent(name)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        handle.seek(toFileOffset: UInt64(bytes))
        handle.write(Data([0]))
        return url
    }

    // MARK: - Manual stop reports the playhead it stopped at

    @MainActor
    func testManualStopKeepsElapsedAndDuration() async throws {
        let final = PlayAlongScore(
            totalNotes: 8, matchedNotes: 3, noteAccuracy: 0.375, timingAccuracy: 1, overall: 0.5625)
        let fake = GatedPlayAlongService(
            notes: line(),
            finalScore: final,
            stoppedSnapshot: PlayAlongSnapshot(
                score: .zero, elapsed: 1.5, duration: 4, isPlaying: false),
            staleSnapshot: PlayAlongSnapshot(
                score: .zero, elapsed: 0.1, duration: 4, isPlaying: true))

        let model = PlayAlongViewModel(service: fake)
        await model.load(midiFile: workspace.appendingPathComponent("roll.mid"), lessonID: 9)
        await model.start()
        // Hold the first poll inside snapshot(), so the playhead stop() reports
        // can only come from the post-finish read.
        let entered = await waitUntil { await fake.snapshotCalls >= 1 }
        XCTAssertTrue(entered, "the poll must reach the service")

        await model.stop()

        XCTAssertFalse(model.isRunning)
        XCTAssertTrue(model.isFinished)
        XCTAssertEqual(model.elapsed, 1.5, accuracy: 0.001,
                       "a manual stop keeps the playhead it stopped at")
        XCTAssertEqual(model.duration, 4, accuracy: 0.001)
        XCTAssertEqual(model.score.overall, 0.5625, accuracy: 0.0001)

        await fake.releaseGate()
    }

    // MARK: - A stale snapshot after stop cannot restart the run

    @MainActor
    func testStaleSnapshotAfterStopIsDiscarded() async throws {
        let final = PlayAlongScore(
            totalNotes: 8, matchedNotes: 6, noteAccuracy: 0.75, timingAccuracy: 1, overall: 0.825)
        // The in-flight poll was taken while the run was live: it would set
        // `isRunning` back to true and wipe the final score if applied.
        let stale = PlayAlongSnapshot(
            score: .zero, elapsed: 0.2, duration: 4, isPlaying: true)
        let fake = GatedPlayAlongService(
            notes: line(),
            finalScore: final,
            stoppedSnapshot: PlayAlongSnapshot(
                score: .zero, elapsed: 3.5, duration: 4, isPlaying: false),
            staleSnapshot: stale)

        let model = PlayAlongViewModel(service: fake)
        await model.load(midiFile: workspace.appendingPathComponent("roll.mid"), lessonID: 9)
        await model.start()
        let entered = await waitUntil { await fake.snapshotCalls >= 1 }
        XCTAssertTrue(entered, "the poll must reach the service")

        await model.stop()
        XCTAssertFalse(model.isRunning)
        XCTAssertTrue(model.isFinished)
        XCTAssertEqual(model.score.overall, 0.825, accuracy: 0.0001)
        XCTAssertEqual(model.elapsed, 3.5, accuracy: 0.001)

        // Now deliver the snapshot the poll was holding all along.
        await fake.releaseGate()
        try? await Task.sleep(nanoseconds: 100_000_000)

        XCTAssertFalse(model.isRunning, "a cancelled poll must not restart the run")
        XCTAssertTrue(model.isFinished)
        XCTAssertEqual(model.score.overall, 0.825, accuracy: 0.0001,
                       "the finished score is not regressed by a stale snapshot")
        XCTAssertEqual(model.elapsed, 3.5, accuracy: 0.001,
                       "the playhead is not rolled back to the stale reading")
        let finishCount = await fake.finishCount
        XCTAssertEqual(finishCount, 1, "one attempt is scored once")
    }

    // MARK: - Bounded MIDI reads

    func testPlayAlongMIDIReadsAValidFilePickedByTheUser() throws {
        let url = try writeMIDI(named: "roll.mid")
        let notes = try PlayAlongMIDI.notes(fileAt: url)

        XCTAssertEqual(notes.count, 1)
        XCTAssertEqual(notes.first?.midiNote, 60)
        XCTAssertEqual(notes.first?.duration ?? 0, 0.5, accuracy: 0.001)
    }

    func testPlayAlongMIDIRefusesAnOversizedFile() throws {
        let url = try writeOversized(
            named: "huge.mid", bytes: PlayAlongMIDI.maximumFileSize + 1)

        XCTAssertThrowsError(try PlayAlongMIDI.notes(fileAt: url)) { error in
            guard case PlayAlongMIDIError.tooLarge(let name, let bytes, let limit) = error else {
                return XCTFail("expected .tooLarge, got \(error)")
            }
            XCTAssertEqual(name, "huge.mid")
            XCTAssertGreaterThan(bytes, limit)
            XCTAssertEqual(limit, PlayAlongMIDI.maximumFileSize)
            XCTAssertTrue(error.localizedDescription.contains("too large"),
                          error.localizedDescription)
        }
    }

    func testPlayAlongMIDIRefusesOversizedData() {
        let oversized = Data(count: PlayAlongMIDI.maximumFileSize + 1)
        XCTAssertThrowsError(try PlayAlongMIDI.notes(data: oversized, name: "huge.mid")) { error in
            guard case PlayAlongMIDIError.tooLarge = error else {
                return XCTFail("expected .tooLarge, got \(error)")
            }
        }
    }

    func testMIDIImporterRefusesAnOversizedFile() throws {
        let url = try writeOversized(
            named: "huge.mid", bytes: MIDIImporter.maximumFileSize + 1)

        XCTAssertThrowsError(try MIDIImporter.analyze(fileAt: url)) { error in
            guard case MIDIImportError.tooLarge(let name, let bytes, let limit) = error else {
                return XCTFail("expected .tooLarge, got \(error)")
            }
            XCTAssertEqual(name, "huge.mid")
            XCTAssertGreaterThan(bytes, limit)
            XCTAssertEqual(limit, MIDIImporter.maximumFileSize)
            XCTAssertTrue(error.localizedDescription.contains("too large"),
                          error.localizedDescription)
        }
    }

    // MARK: - Helpers

    private func waitUntil(
        timeout: TimeInterval = 3,
        _ condition: () async -> Bool
    ) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while !(await condition()) {
            if Date() >= deadline { return false }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
        return true
    }
}

/// Audio-service double whose first `snapshot()` call suspends until the test
/// releases it, so the stop-vs-poll interleaving is deterministic instead of a
/// timing race. The blocked call then returns `staleSnapshot` — the reading
/// that was already in flight when the user pressed stop.
private actor GatedPlayAlongService: PlayAlongServicing {
    private let noteValues: [PlayAlongNote]
    private let finalScore: PlayAlongScore
    private let stoppedSnapshot: PlayAlongSnapshot
    private let staleSnapshot: PlayAlongSnapshot

    private(set) var snapshotCalls = 0
    private(set) var finishCount = 0
    private var gateHeld = true
    private var waiters: [CheckedContinuation<Void, Never>] = []

    init(
        notes: [PlayAlongNote],
        finalScore: PlayAlongScore,
        stoppedSnapshot: PlayAlongSnapshot,
        staleSnapshot: PlayAlongSnapshot
    ) {
        self.noteValues = notes
        self.finalScore = finalScore
        self.stoppedSnapshot = stoppedSnapshot
        self.staleSnapshot = staleSnapshot
    }

    func notes(midiFileAt url: URL) async throws -> [PlayAlongNote] {
        noteValues
    }

    func start(
        midiFileAt url: URL,
        notes: [PlayAlongNote]?,
        exerciseID: Int64?,
        lessonID: Int64?,
        soundFontURL: URL?
    ) async throws {}

    func snapshot() async -> PlayAlongSnapshot {
        snapshotCalls += 1
        if gateHeld {
            gateHeld = false
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                waiters.append(continuation)
            }
            return staleSnapshot
        }
        return stoppedSnapshot
    }

    /// Lets the suspended poll finish with its stale reading.
    func releaseGate() {
        for waiter in waiters {
            waiter.resume()
        }
        waiters.removeAll()
    }

    func finish() async -> PlayAlongScore {
        finishCount += 1
        return finalScore
    }

    func cancel() async {}

    var errorMessage: String? { nil }
}
