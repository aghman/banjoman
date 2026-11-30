import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import Banjoman

/// Hosted-view proof for ban-3pc.1: the real `TablatureView` inside the real
/// `TrackPlayerView` moves its scroll when the shared `PlaybackViewModel`
/// seeks.
///
/// Everything else in `TablatureTests` exercises the model. That is not enough:
/// the acceptance criterion is about what the user sees, and the link between
/// the player's timeline and the tab's window is a modifier on the view. A test
/// that never hosts the view would stay green if that modifier were deleted
/// (ban-9af.7 review rev-20261130-025212-2116 made exactly that point).
final class TablatureHostedViewTests: XCTestCase {

    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanTabHost-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: workspace.appendingPathComponent("Imports/songs", isDirectory: true),
            withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspace { try? FileManager.default.removeItem(at: workspace) }
    }

    /// Kept for the life of the process: the host's XCTest memory checker
    /// crashes when an in-scope hosted window graph is freed (ban-9af.7
    /// precedent), so the graph is deliberately retained rather than released.
    private static var retainedHosts: [AnyObject] = []

    /// Same precedent: a `final class` cannot be nested in a generic function,
    /// so the result box lives on the test class.
    private final class Box<Value> { var value: Value? }

    // MARK: - Fixture

    /// 24 quarter notes at 120 BPM: 12 s of music, well past one viewport.
    private func writeLongMIDI(to relativePath: String) throws -> URL {
        var sequence: MusicSequence?
        XCTAssertEqual(NewMusicSequence(&sequence), noErr)
        let sequenceValue = try XCTUnwrap(sequence)
        defer { DisposeMusicSequence(sequenceValue) }

        var tempoTrack: MusicTrack?
        XCTAssertEqual(MusicSequenceGetTempoTrack(sequenceValue, &tempoTrack), noErr)
        if let tempoTrack {
            XCTAssertEqual(MusicTrackNewExtendedTempoEvent(tempoTrack, 0, 120), noErr)
        }

        var trackRef: MusicTrack?
        XCTAssertEqual(MusicSequenceNewTrack(sequenceValue, &trackRef), noErr)
        let track = try XCTUnwrap(trackRef)
        for beat in 0..<24 {
            var message = MIDINoteMessage(
                channel: 0, note: UInt8(55 + (beat * 3) % 12), velocity: 100,
                releaseVelocity: 0, duration: 0.9)
            XCTAssertEqual(
                MusicTrackNewMIDINoteEvent(track, MusicTimeStamp(beat), &message), noErr)
        }

        var created: Unmanaged<CFData>?
        XCTAssertEqual(
            MusicSequenceFileCreateData(
                sequenceValue,
                MusicSequenceFileTypeID(rawValue: 0x6D696469)!,
                MusicSequenceFileFlags(rawValue: 1),
                0,
                &created),
            noErr)
        let url = workspace.appendingPathComponent(relativePath)
        try (try XCTUnwrap(created).takeRetainedValue() as Data).write(to: url)
        return url
    }

    // MARK: - Run-loop helpers

    /// The hosted tests must be synchronous: an async XCTest method that
    /// re-enters the run loop with a window up SIGSEGVs XCTWaiter on this host.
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
            if case .success = semaphore.wait(timeout: .now() + 0.01) { break }
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        return try box.value!.get()
    }

    private func pump(for seconds: TimeInterval) {
        let deadline = Date().addingTimeInterval(seconds)
        while Date() < deadline {
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.05))
        }
    }

    @MainActor
    private func host(_ view: some View, width: CGFloat = 1000, height: CGFloat = 700)
        -> NSHostingView<AnyView>
    {
        let hosting = NSHostingView(rootView: AnyView(view))
        hosting.frame = NSRect(x: 0, y: 0, width: width, height: height)
        let window = NSWindow(
            contentRect: hosting.frame,
            styleMask: [.titled, .resizable],
            backing: .buffered,
            defer: false)
        window.contentView = hosting
        window.makeKeyAndOrderFront(nil)
        Self.retainedHosts.append(contentsOf: [window, hosting] as [AnyObject])
        return hosting
    }

    // MARK: - Tests

    /// AC: an imported MIDI renders scrolling tab, and the scroll follows seek.
    ///
    /// Nothing here calls `sync` directly — only the view's change handler does.
    /// Deleting that handler from `TablatureView` makes this test fail, which is
    /// the point.
    @MainActor
    func testSeekInPlayerScrollsTheHostedTab() throws {
        let url = try writeLongMIDI(to: "Imports/songs/host.mid")
        let filePath = url.path.replacingOccurrences(of: workspace.path + "/", with: "")
        let songTrack = Track(
            id: 21, title: "Cumberland Gap", tuning: "Open G",
            filePath: filePath, fileType: .midi)

        let playback = try runMain {
            let model = PlaybackViewModel(documentsDirectory: self.workspace)
            await model.load(track: songTrack)
            return model
        }
        // Let the tab parse finish, so the change handler runs against a real
        // document rather than the empty staff.
        let deadline = Date().addingTimeInterval(5)
        while playback.tablature.document == nil && Date() < deadline {
            pump(for: 0.1)
        }
        let document = try XCTUnwrap(
            playback.tablature.document, "the hosted player must have fretted the tune")
        XCTAssertGreaterThan(document.notes.count, 12, "the tune really is long")
        XCTAssertNil(playback.tablature.errorMessage)
        XCTAssertEqual(playback.tablature.scrollOrigin, 0, "a fresh tune starts unscrolled")

        let hosting = host(TrackPlayerView(playback: playback))
        pump(for: 0.6)
        XCTAssertFalse(hosting.subviews.isEmpty, "the player graph instantiated")

        // The scrub the transport bar performs. `seek(to:)` only publishes a new
        // position; the hosted view's change handler is what scrolls the tab.
        try runMain { playback.seek(to: 8) }
        pump(for: 0.6)

        XCTAssertEqual(playback.position, 8, accuracy: 0.0001, "the player moved")
        let scrolled = playback.tablature.scrollOrigin
        XCTAssertGreaterThan(scrolled, 0,
                             "the hosted view must scroll the tab when the player seeks")
        XCTAssertEqual(playback.tablature.position, 8, accuracy: 0.0001,
                       "the tab's playhead is the player's position, not a second clock")

        // And back again — a seek is bidirectional.
        try runMain { playback.seek(to: 1) }
        pump(for: 0.6)
        XCTAssertLessThan(playback.tablature.scrollOrigin, scrolled,
                          "seeking back rewinds the tab")
    }

    /// The resize counterpart to the seek test: changing the hosted width while
    /// playback is paused must re-anchor the window, because a different width
    /// fits a different amount of music. Covers `.onChange(of: width)`.
    @MainActor
    func testResizeWhilePausedReAnchorsTheHostedTab() throws {
        let url = try writeLongMIDI(to: "Imports/songs/resize.mid")
        let filePath = url.path.replacingOccurrences(of: workspace.path + "/", with: "")
        let songTrack = Track(
            id: 31, title: "Resized", filePath: filePath, fileType: .midi)

        let playback = try runMain {
            let model = PlaybackViewModel(documentsDirectory: self.workspace)
            await model.load(track: songTrack)
            return model
        }
        let deadline = Date().addingTimeInterval(5)
        while playback.tablature.document == nil && Date() < deadline {
            pump(for: 0.1)
        }
        _ = try XCTUnwrap(playback.tablature.document, "the tune must be fretted")

        let hosting = host(TrackPlayerView(playback: playback), width: 1000, height: 700)
        pump(for: 0.5)

        try runMain { playback.seek(to: 8) }   // seek, then pause: position is static
        pump(for: 0.5)
        let wide = playback.tablature.scrollOrigin
        XCTAssertGreaterThan(wide, 0, "the seek scrolled the wide window")

        // Narrow the window without touching the transport.
        hosting.frame = NSRect(x: 0, y: 0, width: 500, height: 700)
        pump(for: 0.6)

        let narrow = playback.tablature.scrollOrigin
        XCTAssertGreaterThan(narrow, wide,
                             "a narrower viewport must re-anchor the same playhead")
        XCTAssertEqual(playback.position, 8, accuracy: 0.0001, "and the playhead did not move")
    }

    /// Scroll math only, no window: the anchor the view model publishes is the
    /// one a scrolled document produces, and it survives a re-entrant update.
    @MainActor
    func testScrollFollowsPlaybackTick() async throws {
        let url = try writeLongMIDI(to: "Imports/songs/tick.mid")
        let filePath = url.path.replacingOccurrences(of: workspace.path + "/", with: "")
        let playback = PlaybackViewModel(documentsDirectory: workspace)
        await playback.load(track: Track(
            title: "Tick", filePath: filePath, fileType: .midi))
        for _ in 0..<100 where playback.tablature.document == nil {
            try await Task.sleep(nanoseconds: 20_000_000)
        }

        // All three samples sit past the anchor, so none of them is clamped at
        // the start of the roll: equal steps must give equal scroll.
        playback.tablature.sync(to: 3, viewportWidth: 300)
        let start = playback.tablature.scrollOrigin
        playback.tablature.sync(to: 6, viewportWidth: 300)
        let middle = playback.tablature.scrollOrigin
        playback.tablature.sync(to: 9, viewportWidth: 300)
        let end = playback.tablature.scrollOrigin

        XCTAssertGreaterThan(start, 0, "3 s in, the window has already left the top")
        XCTAssertGreaterThan(middle, start)
        XCTAssertGreaterThan(end, middle)
        XCTAssertEqual(end - middle, middle - start, accuracy: 0.0001,
                       "equal time steps scroll equal distances")
    }
}
