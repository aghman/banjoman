import XCTest
@testable import Banjoman

/// ban-bo3: the AVMIDIPlayer natural-completion handler must invalidate the
/// 0.1 s progress timer, not just end the session and set `.stopped`.
///
/// A leftover timer is invisible from outside the model — `tickProgress()`
/// early-returns unless `state` is `.playing`, so neither `state` nor
/// `position` can show it — so these tests read `isProgressTimerRunning` while
/// a real (very short) file runs to its end through the same `play()` /
/// `resume()` calls the transport UI makes.
final class PlaybackCompletionTimerTests: XCTestCase {

    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("ban-bo3-\(UUID().uuidString)", isDirectory: true)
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

    // MARK: - Completions

    @MainActor
    func testNaturalCompletionStopsProgressTimer() async throws {
        let playback = makePlayback()
        var summaries: [PlaybackSessionSummary] = []
        playback.onSessionEnded = { summaries.append($0) }

        await playback.load(track: try writeMIDI(quarterNotes: 2))
        playback.setTempo(2.0)                  // ~0.5 s of real time
        playback.play()
        XCTAssertTrue(playback.isProgressTimerRunning, "play() schedules the 0.1 s tick")

        await waitUntil(timeout: 5) { !playback.isPlaying }

        XCTAssertEqual(playback.state, .stopped, "the file ran to its end")
        XCTAssertFalse(playback.isProgressTimerRunning,
                       "natural completion must invalidate the progress timer")
        XCTAssertEqual(summaries.count, 1, "…and the session still ends, exactly once")
    }

    /// There is deliberately no `resume()` variant here: `AVMIDIPlayer` also
    /// invokes its completion handler on `stop()`, which `pause()` calls, so a
    /// paused run reports completion before `resume()` is even reached and a
    /// "resumed run reaches its end" test would only measure that stale
    /// handler (filed as a follow-up — see ban-bo3's comment). Both call sites
    /// go through the same `finishNaturally()`, which the test above covers.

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
                XCTFail("timed out waiting for playback to reach its natural end",
                        file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }
}
