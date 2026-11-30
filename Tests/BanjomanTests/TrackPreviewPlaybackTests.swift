import XCTest
import AppKit
import SwiftUI
import GRDB
@testable import Banjoman

/// Covers ban-9af.7: the track preview pane + full player wiring.
///
/// Acceptance criteria:
///   • selecting a track loads it
///   • play/pause/seek/loop work from both views
///
/// "Both views" means one shared `PlaybackViewModel`: `LibraryView` loads the
/// selection into it, `TrackPreviewPane` and `TrackPlayerView` render and
/// drive it. The tests exercise that single instance the way the views do.
final class TrackPreviewPlaybackTests: XCTestCase {

    private var database: AppDatabase!
    private var repository: SongRepository!
    private var tempDirectory: URL!

    override func setUpWithError() throws {
        database = try AppDatabase.inMemory()
        repository = SongRepository(database: database)
        tempDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ban-9af7-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: tempDirectory.appendingPathComponent("Imports/songs", isDirectory: true),
            withIntermediateDirectories: true)
        try writeMIDI(named: "cripple.mid", notes: 8, to: "Imports/songs/cripple.mid")
        try writeMIDI(named: "joe.mid", notes: 8, to: "Imports/songs/joe.mid")
    }

    override func tearDownWithError() throws {
        repository = nil
        database = nil
        try? FileManager.default.removeItem(at: tempDirectory)
    }

    // MARK: - Fixtures

    /// Minimal format-0 SMF: `notes` quarter notes at 120 BPM, 96 PPQ.
    /// Eight notes ≈ 4 s, long enough for loop-boundary assertions.
    private func writeMIDI(named fileName: String, notes: Int, to relativePath: String) throws {
        var events: [UInt8] = []
        for index in 0..<notes {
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

        let url = tempDirectory.appendingPathComponent(relativePath)
        try Data(bytes).write(to: url)
    }

    @MainActor
    private func makePlayback() -> PlaybackViewModel {
        let playback = PlaybackViewModel(documentsDirectory: tempDirectory)
        playback.loadSoundFont()
        return playback
    }

    @discardableResult
    private func addSong(title: String, path: String) async throws -> Song {
        try await repository.add(Song(
            title: title,
            artist: "Test",
            tuning: "Open G",
            difficulty: 2,
            filePath: path,
            fileFormat: "mid"))
    }

    // MARK: - AC1: selecting a track loads it

    @MainActor
    func testSelectingSongLoadsItIntoPlayer() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }

        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        let loaded = try XCTUnwrap(playback.currentTrack)
        XCTAssertEqual(loaded.id, song.id)
        XCTAssertEqual(loaded.title, "Cripple Creek")
        XCTAssertEqual(playback.state, .stopped,
                       "selection loads the file ready-to-play, it does not auto-start")
        XCTAssertGreaterThan(playback.duration, 3.0, "the MIDI timeline must be readable")
        XCTAssertEqual(playback.position, 0)
        XCTAssertNil(playback.errorMessage)
    }

    @MainActor
    func testChangingSelectionSwapsLoadedTrack() async throws {
        let cripple = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let joe = try await addSong(title: "Old Joe Clark", path: "Imports/songs/joe.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 2 }

        model.selectedSongID = try XCTUnwrap(cripple.id)
        await model.loadSelectedTrack(into: playback)
        XCTAssertEqual(playback.currentTrack?.title, "Cripple Creek")

        model.selectedSongID = try XCTUnwrap(joe.id)
        await model.loadSelectedTrack(into: playback)
        XCTAssertEqual(playback.currentTrack?.title, "Old Joe Clark")
        XCTAssertEqual(playback.currentTrack?.id, joe.id)
    }

    @MainActor
    func testClearingSelectionStopsPlayer() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }

        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)
        playback.play()
        XCTAssertTrue(playback.state.isPlaying)

        model.selectedSongID = nil
        await model.loadSelectedTrack(into: playback)
        XCTAssertEqual(playback.state, .idle)
        XCTAssertNil(playback.currentTrack)
    }

    @MainActor
    func testReloadingSameSelectionDoesNotRewindPlayingTrack() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }

        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)
        playback.play()
        playback.pause()
        let position = playback.position

        // The view task re-fires on selection churn; the already-loaded track
        // must survive untouched (a re-load would rewind it).
        await model.loadSelectedTrack(into: playback)
        XCTAssertTrue(playback.state.isPaused)
        XCTAssertEqual(playback.position, position)
        XCTAssertEqual(playback.currentTrack?.id, song.id)
    }

    // MARK: - AC2: play/pause/seek/loop through the shared model

    @MainActor
    func testPlayPauseResumeStopCycle() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }
        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        // Preview pane play button.
        playback.togglePlayPause()
        XCTAssertTrue(playback.state.isPlaying)
        XCTAssertNil(playback.errorMessage)

        // …pause from the same control, resume from the full player's.
        playback.togglePlayPause()
        XCTAssertTrue(playback.state.isPaused)
        let pausedAt = playback.position
        playback.togglePlayPause()
        XCTAssertTrue(playback.state.isPlaying)
        XCTAssertGreaterThanOrEqual(playback.position, pausedAt)

        playback.stop()
        XCTAssertEqual(playback.state, .idle)
        XCTAssertEqual(playback.position, 0)
    }

    @MainActor
    func testSeekPublishesPositionAndClampsToTimeline() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }
        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        // Scrub while stopped: the bar must follow (state carries no position).
        playback.seek(to: 1.5)
        XCTAssertEqual(playback.position, 1.5, accuracy: 0.05)
        XCTAssertEqual(playback.state, .stopped)

        // Bounds are clamped, never negative or past the end.
        playback.seek(to: -3)
        XCTAssertEqual(playback.position, 0, accuracy: 0.001)
        playback.seek(to: 600)
        XCTAssertEqual(playback.position, playback.duration, accuracy: 0.05)

        // Scrub while paused keeps the paused payload in sync.
        playback.pause()
        playback.seek(to: 2.0)
        XCTAssertEqual(playback.state, .paused(currentPosition: 2.0, duration: playback.duration),
                       "paused state must carry the seeked position",
                       file: #filePath, line: #line)
    }

    @MainActor
    func testTempoStaysInHalfToDoubleRange() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }
        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        playback.setTempo(1.35)
        XCTAssertEqual(playback.tempo, 1.35, accuracy: 0.001)
        playback.setTempo(3.0)
        XCTAssertEqual(playback.tempo, 2.0, "upper bound is 2.0×")
        playback.setTempo(0.1)
        XCTAssertEqual(playback.tempo, 0.5, "lower bound is 0.5×")
        XCTAssertNil(playback.errorMessage)
    }

    @MainActor
    func testLoopMarksFromPlayhead() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }
        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        XCTAssertFalse(playback.isLoopActive)

        playback.seek(to: 0.8)
        playback.markLoopStart()
        playback.seek(to: 2.4)
        playback.markLoopEnd()
        XCTAssertEqual(playback.loopStart ?? -1, 0.8, accuracy: 0.05)
        XCTAssertEqual(playback.loopEnd ?? -1, 2.4, accuracy: 0.05)
        XCTAssertTrue(playback.isLoopActive)

        // A/B in the wrong order are refused; the valid range survives.
        playback.seek(to: 3.0)
        playback.markLoopStart()
        playback.seek(to: 0.2)
        playback.markLoopEnd()
        XCTAssertEqual(playback.loopStart ?? -1, 0.8, accuracy: 0.05)
        XCTAssertEqual(playback.loopEnd ?? -1, 2.4, accuracy: 0.05)

        playback.clearLoop()
        XCTAssertFalse(playback.isLoopActive)
        XCTAssertNil(playback.loopStart)
        XCTAssertNil(playback.loopEnd)
    }

    @MainActor
    func testSetLoopRangeClampsAndRejectsCollapsedRange() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }
        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        playback.setLoopRange(start: -5, end: 999)
        XCTAssertEqual(playback.loopStart ?? -1, 0, accuracy: 0.001)
        XCTAssertEqual(playback.loopEnd ?? -1, playback.duration, accuracy: 0.05)

        playback.setLoopRange(start: 2.0, end: 1.0)   // collapsed → rejected
        XCTAssertEqual(playback.loopStart ?? -1, 0, accuracy: 0.001,
                       "an invalid range must not clobber the current loop")
        XCTAssertEqual(playback.loopEnd ?? -1, playback.duration, accuracy: 0.05)
    }

    @MainActor
    func testNewTrackLoadClearsPreviousLoop() async throws {
        let cripple = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let joe = try await addSong(title: "Old Joe Clark", path: "Imports/songs/joe.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 2 }

        model.selectedSongID = try XCTUnwrap(cripple.id)
        await model.loadSelectedTrack(into: playback)
        playback.setLoopRange(start: 0.5, end: 1.5)
        XCTAssertTrue(playback.isLoopActive)

        model.selectedSongID = try XCTUnwrap(joe.id)
        await model.loadSelectedTrack(into: playback)
        XCTAssertFalse(playback.isLoopActive,
                       "a stale loop from the previous track must not wrap the new one")
    }

    @MainActor
    func testWrappedPositionPureRule() {
        // Past the end → back to start.
        XCTAssertEqual(
            PlaybackViewModel.wrappedPosition(0.5, start: 0.1, end: 0.4), 0.1)
        // At the boundary exactly → wrap.
        XCTAssertEqual(
            PlaybackViewModel.wrappedPosition(0.4, start: 0.1, end: 0.4), 0.1)
        // Inside the range → no wrap.
        XCTAssertNil(
            PlaybackViewModel.wrappedPosition(0.3, start: 0.1, end: 0.4))
        // No loop configured → never wraps.
        XCTAssertNil(
            PlaybackViewModel.wrappedPosition(9, start: nil, end: nil))
        // End without start ("pending B") → no wrap: the rule agrees with
        // isLoopActive being false (review rev-20261130-021200-7609).
        XCTAssertNil(
            PlaybackViewModel.wrappedPosition(9, start: nil, end: 4))
    }

    @MainActor
    func testPendingLoopEndStaysInactiveUntilStartIsMarked() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }
        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        // Mark B first: stored, but no loop and no wrap (UI says "No loop").
        playback.seek(to: 2.0)
        playback.markLoopEnd()
        XCTAssertEqual(playback.loopEnd ?? -1, 2.0, accuracy: 0.05)
        XCTAssertNil(playback.loopStart)
        XCTAssertFalse(playback.isLoopActive)
        XCTAssertNil(PlaybackViewModel.wrappedPosition(3.0,
                                                       start: playback.loopStart,
                                                       end: playback.loopEnd))

        // Complete the range with A: now active and the same tick wraps.
        playback.seek(to: 0.5)
        playback.markLoopStart()
        XCTAssertTrue(playback.isLoopActive)
        XCTAssertEqual(PlaybackViewModel.wrappedPosition(3.0,
                                                         start: playback.loopStart,
                                                         end: playback.loopEnd),
                       playback.loopStart,
                       "wrap outcome must agree with isLoopActive")
    }

    @MainActor
    func testLoopWrapsPlaybackBeforeNaturalEnd() async throws {
        let song = try await addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }
        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        let end = playback.duration - 0.2
        let start = playback.duration - 1.0
        playback.seek(to: end)
        playback.setLoopRange(start: start, end: end)
        playback.play()

        // Run well past the file's natural end: without the loop the player
        // would have finished (state → .stopped via the completion handler).
        pumpMainLoop(for: 0.8)
        XCTAssertTrue(playback.state.isPlaying,
                      "the loop must keep the track playing past its end")
        let tickPosition: TimeInterval
        switch playback.state {
        case .playing(let pos, _): tickPosition = pos
        default: tickPosition = -1
        }
        XCTAssertLessThanOrEqual(tickPosition, end + 0.2,
                                 "position must stay inside the loop range")

        playback.stop()
        XCTAssertEqual(playback.state, .idle)
    }

    // MARK: - Both-views structure

    @MainActor
    func testPreviewPaneAndPlayerRenderOneSharedModel() throws {
        let playback = makePlayback()
        let song = Song(title: "Cripple Creek", filePath: "Imports/songs/cripple.mid",
                        fileFormat: "mid")
        let preview = TrackPreviewPane(song: song, playback: playback)
        let player = TrackPlayerView(playback: playback)

        // Both views hold the identical instance — no private copies — so a
        // transport action in either is visible in the other.
        func child(_ view: Any, _ key: String) -> Any? {
            Mirror(reflecting: view).children.first { $0.label == key }?.value
        }
        let previewModel = child(preview, "playback") as? PlaybackViewModel
        let playerModel = child(player, "playback") as? PlaybackViewModel
        XCTAssertTrue(previewModel === playback)
        XCTAssertTrue(playerModel === playback)

        // An action taken "in the preview" reads back "in the player".
        playback.seek(to: 0)  // no track loaded: seek is a safe no-op
        XCTAssertEqual(playerModel?.position, previewModel?.position)
    }

    // MARK: - Helpers

    @MainActor
    private func waitUntil(
        timeout: TimeInterval = 3,
        file: StaticString = #filePath,
        line: UInt = #line,
        _ condition: @MainActor () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() >= deadline {
                XCTFail("timed out waiting for library state", file: file, line: line)
                return
            }
            try? await Task.sleep(nanoseconds: 5_000_000)
        }
    }

    /// Spins the main run loop so the 0.1 s progress timer fires while the
    /// test waits out a real-time playback interval.
    private func pumpMainLoop(for seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            RunLoop.main.run(mode: .default, before: until)
        }
    }

    /// Box to shuttle one result out of a `Task` without data-race capture.
    private final class Box<T> { var value: T? }

    // MARK: - XCTest memory-checker workaround (hosted-window test)
    //
    // Xcode's XCTest memory checker crashes this host (macOS 27 beta +
    // Xcode 26 toolchain): its scope walk shells out to the memorygraph
    // helper, `fopen` fails, and the parser dereferences garbage (SIGSEGV in
    // `-[XCTMemoryChecker _assertInvalidObjectsDeallocatedAfterScope:]`) —
    // killing the whole xctest runner. It only misbehaves when objects
    // allocated inside a test scope are freed during/after it, so the
    // window-hosting test keeps its view graph ALLOCATED for the lifetime of
    // the process (see `staticRetainedWindows`): nothing freed → nothing to
    // walk → no crash, and no framework internals are patched. One leaked
    // 1100x700 offscreen window in a test process is inert; every assertion
    // below still runs.

    private static var staticRetainedState: [AnyObject] = []

    /// Runs an async main-actor closure from a *synchronous* test by pumping
    /// the main run loop until it finishes. The full-player presentation test
    /// has to be synchronous: an `async` XCTest method already waits on the
    /// main thread via `XCTWaiter`, and a hosted `NSWindow` re-entering the
    /// run loop from there crashed that waiter (SIGSEGV in
    /// `_synchronouslyWaitForTimeInterval:`) — the pattern this replaces.
    private func runMain<T>(
        _ body: @escaping @MainActor () async throws -> T
    ) throws -> T {
        let box = Box<Result<T, Error>>()
        let semaphore = DispatchSemaphore(value: 0)
        Task { @MainActor in
            do { box.value = .success(try await body()) }
            catch { box.value = .failure(error) }
            semaphore.signal()
        }
        while true {
            if case DispatchTimeoutResult.success = semaphore.wait(timeout: .now() + 0.01) {
                break
            }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return try box.value!.get()
    }

    // MARK: - Full player presentation (review rev-20261130-025212-2116)

    /// Hosts the REAL `LibraryView` inside the same `NavigationSplitView`
    /// detail column the app uses, writes the presentation state exactly the
    /// way the "Open Player" button and the row double-click do, and asserts
    /// `TrackPlayerView`'s `onAppear` actually fires. The original wiring
    /// attached `.navigationDestination(isPresented:)` with no stack above it,
    /// which SwiftUI treats as "target the next column" — there is none after
    /// the detail column, so the destination was inert while every non-hosted
    /// test stayed green.
    @MainActor
    func testOpenPlayerPresentationActuallyPushesPlayer() throws {
        let song = try runMain {
            try await self.addSong(title: "Cripple Creek", path: "Imports/songs/cripple.mid")
        }
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        try runMain { await self.waitUntil { model.tracks.count == 1 } }
        model.selectedSongID = try XCTUnwrap(song.id)
        try runMain { await model.loadSelectedTrack(into: playback) }
        XCTAssertEqual(playback.playerViewAppearances, 0)

        let presentation = PlayerPresentation()
        let root = NavigationSplitView {
            Text("sidebar")
        } detail: {
            LibraryView(playbackModel: playback, model: model, presentation: presentation)
        }
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(x: 0, y: 0, width: 1100, height: 700)
        let window = NSWindow(contentRect: hosting.frame,
                              styleMask: [.titled, .resizable],
                              backing: .buffered, defer: false)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        // Keep the whole graph allocated for the life of the process — the
        // host's XCTest memory checker crashes when in-scope objects are
        // freed (see the MARK comment above). Deliberate, documented "leak".
        let retained: [AnyObject] = [window, hosting, presentation, model, playback]
        Self.staticRetainedState.append(contentsOf: retained)

        pumpMainLoop(for: 0.5)
        XCTAssertEqual(playback.playerViewAppearances, 0,
                       "the player must not present itself before the user asks")

        // The state write the buttons make (LibraryView "Open Player" /
        // double-click): `presentation.isShown = true`.
        presentation.isShown = true

        let deadline = Date().addingTimeInterval(3)
        while playback.playerViewAppearances == 0 && Date() < deadline {
            pumpMainLoop(for: 0.1)
        }
        XCTAssertEqual(playback.playerViewAppearances, 1,
                       "TrackPlayerView must actually be pushed over the library detail column")
    }

    // MARK: - Non-MIDI selection (review MINOR)

    /// A `.gp5` row has no AVMIDIPlayer pipeline yet; selecting it must show a
    /// neutral "not available" notice instead of throwing the file at
    /// `AVMIDIPlayer` and surfacing a raw CoreAudio failure in red.
    @MainActor
    func testNonMIDISongShowsNeutralNoticeNotCoreAudioError() async throws {
        let song = try await repository.add(Song(
            title: "Salty Dog",
            filePath: "Imports/songs/salty.gp5",
            fileFormat: "gp5"))
        let model = LibraryViewModel(repository: repository)
        let playback = makePlayback()
        await waitUntil { model.tracks.count == 1 }

        model.selectedSongID = try XCTUnwrap(song.id)
        await model.loadSelectedTrack(into: playback)

        XCTAssertNil(playback.currentTrack,
                     "no AVMIDIPlayer load may be attempted for a Guitar Pro row")
        let notice = try XCTUnwrap(playback.previewNotice)
        XCTAssertTrue(notice.contains("GP5"), "notice must name the format: \(notice)")
        XCTAssertNil(playback.errorMessage,
                     "an unsupported format is not a load failure — no red error")

        // Clearing the selection clears the notice too.
        model.selectedSongID = nil
        await model.loadSelectedTrack(into: playback)
        XCTAssertNil(playback.previewNotice)
    }
}
