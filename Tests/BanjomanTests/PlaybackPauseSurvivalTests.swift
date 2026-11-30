import XCTest
@testable import Banjoman

/// ban-dbp: `AVMIDIPlayer` invokes its `play(completionHandler:)` block from
/// `stop()`, and `pause()` stops the player to freeze the position. The
/// completion that pause provokes used to land ~0.1–0.3 s later and run
/// `finishNaturally()`, flipping a paused run to `.stopped`; `resume()`
/// (guarded on `.paused`) then no-opped and play→pause→resume silently failed
/// to restart.
///
/// These tests drive a real (short) MIDI file through the transport calls the
/// UI makes and wait past the window where the stale callback used to arrive.
final class PlaybackPauseSurvivalTests: XCTestCase {

    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("ban-dbp-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workspace, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: workspace)
    }

    // MARK: - Fixtures

    /// Minimal format-0 SMF at 120 BPM, 96 PPQ: every entry is a quarter note,
    /// so the file lasts `quarterNotes / 2` seconds at 1× tempo.
    private func writeMIDI(quarterNotes: Int) throws -> Track {
        var events: [UInt8] = []
        for index in 0..<quarterNotes {
            let note = UInt8(60 + index % 12)
            events += [0x60, 0x90, note, 0x40, 0x60, 0x80, note, 0x40]
        }
        events += [0x00, 0xFF, 0x2F, 0x00]

        var bytes: [UInt8] = [
            0x4D, 0x54, 0x68, 0x64, 0x00, 0x00, 0x00, 0x06, 0x00, 0x00, 0x00, 0x01, 0x00, 0x60,
            0x4D, 0x54, 0x72, 0x6B,
        ]
        let count = UInt32(events.count)
        bytes += [UInt8((count >> 24) & 0xFF), UInt8((count >> 16) & 0xFF),
                  UInt8((count >> 8) & 0xFF), UInt8(count & 0xFF)]
        bytes += events

        let relativePath = "short-\(UUID().uuidString).mid"
        try Data(bytes).write(to: workspace.appendingPathComponent(relativePath))
        return Track(title: "Short", filePath: relativePath, fileType: .midi)
    }

    @MainActor
    private func makePlayback() -> PlaybackViewModel {
        let playback = PlaybackViewModel(documentsDirectory: workspace)
        playback.loadSoundFont()
        return playback
    }

    /// A file long enough that only an explicit transport call can end it
    /// inside a test (32 quarters = 16 s at 1×).
    private let longFileQuarters = 32

    // MARK: - pause() must not be undone by the stop()-driven completion

    /// AC: "pause survives 300 ms". The bead's probe showed `state=stopped`
    /// after pause + 300 ms; the paused run has to stay paused.
    @MainActor
    func testPauseSurvivesTheCompletionHandlerPast300ms() async throws {
        let playback = makePlayback()
        await playback.load(track: try writeMIDI(quarterNotes: longFileQuarters))
        playback.play()
        XCTAssertTrue(playback.isPlaying, "play() starts the run")

        try await Task.sleep(nanoseconds: 100_000_000)   // let it move a little
        playback.pause()
        let pausedState = playback.state
        guard case .paused(let pausedAt, let pausedDuration) = pausedState else {
            return XCTFail("pause() must publish .paused, got \(pausedState)")
        }
        XCTAssertFalse(playback.isProgressTimerRunning, "pause() stops the 0.1 s tick")

        // The stale completion used to land within 0.1–0.3 s of stop().
        try await Task.sleep(nanoseconds: 500_000_000)

        guard case .paused(let stillAt, let stillDuration) = playback.state else {
            return XCTFail("a paused run must stay .paused, got \(playback.state)")
        }
        XCTAssertEqual(stillAt, pausedAt, accuracy: 1e-9,
                       "the paused position must not move")
        XCTAssertEqual(stillDuration, pausedDuration, accuracy: 1e-9)
        XCTAssertEqual(playback.position, pausedAt, accuracy: 1e-9)
        XCTAssertFalse(playback.isPlaying)
        XCTAssertFalse(playback.isProgressTimerRunning,
                       "no timer may be resurrected by a stale completion")
    }

    /// AC: "resume restarts". `resume()` is guarded on `.paused`, so the pause
    /// surviving is what makes this possible at all — assert both halves.
    @MainActor
    func testResumeAfterPauseRestartsPlayback() async throws {
        let playback = makePlayback()
        await playback.load(track: try writeMIDI(quarterNotes: longFileQuarters))
        playback.play()
        try await Task.sleep(nanoseconds: 100_000_000)
        playback.pause()
        guard case .paused(let pausedAt, _) = playback.state else {
            return XCTFail("pause() must publish .paused, got \(playback.state)")
        }
        try await Task.sleep(nanoseconds: 400_000_000)   // past the stale callback

        playback.resume()

        XCTAssertTrue(playback.isPlaying, "resume() must actually restart the run")
        XCTAssertTrue(playback.isProgressTimerRunning, "resume() reschedules the tick")
        guard case .playing(let resumedAt, _) = playback.state else {
            return XCTFail("resume() must publish .playing, got \(playback.state)")
        }
        XCTAssertEqual(resumedAt, pausedAt, accuracy: 1e-9,
                       "resume() must continue from the paused position")

        // …and the transport really advances again (one tick is 0.1 s).
        await waitUntil(timeout: 2) { playback.position > pausedAt }
        XCTAssertGreaterThan(playback.position, pausedAt,
                             "a resumed run must advance past the paused position")
    }

    /// Toggling play → pause → resume through the shared control
    /// (`togglePlayPause`) must land in `.playing`, not stay `.stopped`/`.paused`.
    @MainActor
    func testTogglePlayPauseResumeThroughTheSharedControl() async throws {
        let playback = makePlayback()
        await playback.load(track: try writeMIDI(quarterNotes: longFileQuarters))

        playback.togglePlayPause()                        // play
        XCTAssertTrue(playback.isPlaying)
        try await Task.sleep(nanoseconds: 120_000_000)
        playback.togglePlayPause()                        // pause
        XCTAssertFalse(playback.isPlaying)
        try await Task.sleep(nanoseconds: 400_000_000)    // past the stale callback
        guard case .paused = playback.state else {
            return XCTFail("a toggled pause must stay .paused, got \(playback.state)")
        }
        playback.togglePlayPause()                        // resume

        XCTAssertTrue(playback.isPlaying,
                      "play → pause → resume must end up playing, got \(playback.state)")
    }

    /// A stale completion arriving after `stop()` must not turn `.idle` into
    /// `.stopped`: same `stop()`-provoked callback, same guard.
    @MainActor
    func testStopCompletionCannotOverwriteIdle() async throws {
        let playback = makePlayback()
        await playback.load(track: try writeMIDI(quarterNotes: longFileQuarters))
        playback.play()
        try await Task.sleep(nanoseconds: 100_000_000)

        playback.stop()
        XCTAssertEqual(playback.state, .idle)

        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertEqual(playback.state, .idle,
                       "a stop()-provoked completion must not overwrite .idle")
    }

    /// The guard must not swallow the real thing: a file still runs to its end
    /// and reports `.stopped` (ban-bo3's natural-completion path).
    @MainActor
    func testNaturalCompletionStillStops() async throws {
        let playback = makePlayback()
        await playback.load(track: try writeMIDI(quarterNotes: 2))
        playback.setTempo(2.0)                            // ~0.5 s of real time
        playback.play()

        await waitUntil(timeout: 5) { !playback.isPlaying }
        XCTAssertEqual(playback.state, .stopped,
                       "the file reached its end and the run was retired")
        XCTAssertFalse(playback.isProgressTimerRunning)
    }

    // MARK: - Helpers

    @MainActor
    private func waitUntil(
        timeout: TimeInterval,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for the playback condition",
                        file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
