import AppKit
import AVFoundation
import SwiftUI
import XCTest
@testable import Banjoman

/// Hosted-view proofs for ban-3pc.2: the real `FretboardView` inside the real
/// `TrackPlayerView` and `PlayAlongView` receives the player's feed and sync.
///
/// `FretboardTests` covers the clock and the AC frame math in the pure layer.
/// That would stay green with every change handler deleted from the views — the
/// link between the shared models and the fretboard lives in view modifiers, so
/// these tests host the real graphs and drive the real models (ban-3pc.1
/// precedent: the tab hosted tests found exactly this class of dead wire).
final class FretboardHostedViewTests: XCTestCase {

    private var workspace: URL!

    override func setUpWithError() throws {
        workspace = FileManager.default.temporaryDirectory
            .appendingPathComponent("BanjomanFretHost-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: workspace.appendingPathComponent("Imports/songs", isDirectory: true),
            withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let workspace { try? FileManager.default.removeItem(at: workspace) }
    }

    /// Kept for the life of the process: the host's XCTest memory checker
    /// crashes when an in-scope hosted window graph is freed (ban-9af.7 /
    /// ban-3pc.1 precedent), so the graph is deliberately retained.
    private static var retainedHosts: [AnyObject] = []

    private final class Box<Value> { var value: Value? }

    // MARK: - Run-loop helpers (same proven shape as the tab hosted tests)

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

    // MARK: - Fixture

    /// 24 quarter notes at 120 BPM (0.5 s per note, 0.45 s sounding) — the AC's
    /// tempo. Same CoreAudio write path as the tab hosted tests.
    private func writeMIDI(to relativePath: String) throws -> URL {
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

    private func positions(_ frame: FretboardFrame) -> Set<String> {
        Set(frame.markers.map { "\($0.string):\($0.fret)" })
    }

    // MARK: - Player host

    /// AC wiring, player path: the hosted `TrackPlayerView` feeds the tab
    /// document into the fretboard and keeps its clock anchored to the player.
    /// Deleting the `.onChange(of: playback.tablature.document)` handler leaves
    /// the events empty; deleting `.onChange(of: playback.position)` leaves the
    /// clock anchored at 0 after a seek. Both red-checks were run.
    @MainActor
    func testHostedPlayerFeedsAndSyncsTheFretboard() throws {
        let url = try writeMIDI(to: "Imports/songs/fret-player.mid")
        let filePath = url.path.replacingOccurrences(of: workspace.path + "/", with: "")
        let track = Track(
            id: 41, title: "Cumberland Gap", tuning: "Open G",
            filePath: filePath, fileType: .midi)

        let playback = try runMain {
            let model = PlaybackViewModel(documentsDirectory: self.workspace)
            await model.load(track: track)
            return model
        }
        let deadline = Date().addingTimeInterval(5)
        while playback.tablature.document == nil && Date() < deadline {
            pump(for: 0.1)
        }
        let document = try XCTUnwrap(playback.tablature.document, "the tune must be fretted")

        // Before the view exists the fretboard has no feed — the host wires it.
        XCTAssertTrue(playback.fretboard.events.isEmpty)

        _ = host(TrackPlayerView(playback: playback))
        pump(for: 0.6)

        // Feed: the hosted view pushed the same document the tab renders.
        XCTAssertEqual(playback.fretboard.events.count, document.notes.count,
                       "the hosted view must load the tab document into the fretboard")

        // Sync: a transport seek — nothing but the view's change handler moves
        // the fretboard clock.
        try runMain { playback.seek(to: 2.5) }
        pump(for: 0.6)
        XCTAssertEqual(playback.fretboard.clock.position, 2.5, accuracy: 1e-6,
                       "the hosted view must re-anchor the fretboard clock on seek")
        XCTAssertFalse(playback.fretboard.clock.isPlaying, "stopped stays stopped")

        // And the lit positions at the seek target are the tab's own active
        // notes — one source, one clock, tab and fretboard agree on screen.
        let lit = positions(playback.fretboard.frame(at: Date()))
        let sounding = Set(document.activeNotes(at: 2.5).map { "\($0.string):\($0.fret)" })
        XCTAssertEqual(lit, sounding)
        XCTAssertFalse(lit.isEmpty, "the seek landed mid-note, so the proof is real")

        // Stop clears both surfaces from the model side.
        try runMain { playback.stop() }
        XCTAssertTrue(playback.fretboard.events.isEmpty)
    }

    /// ban-x1n: the hosted `TrackPlayerView` re-anchors the fretboard clock on
    /// TEMPO and LOOP edits, not only position ticks — `setTempo` and the loop
    /// marks publish no position, so no other handler can reach the clock.
    /// Deleting the `.onChange(of: playback.tempo)` or loop handlers leaves
    /// the rate at 1 / the clamp nil here (red-check path).
    @MainActor
    func testHostedPlayerReanchorsFretboardOnTempoAndLoop() throws {
        let url = try writeMIDI(to: "Imports/songs/fret-anchor.mid")
        let filePath = url.path.replacingOccurrences(of: workspace.path + "/", with: "")
        let track = Track(
            id: 43, title: "Reanchor Reel", tuning: "Open G",
            filePath: filePath, fileType: .midi)

        let playback = try runMain {
            let model = PlaybackViewModel(documentsDirectory: self.workspace)
            await model.load(track: track)
            return model
        }
        XCTAssertGreaterThan(playback.duration, 1, "the fixture carries a real timeline")
        _ = host(TrackPlayerView(playback: playback))
        pump(for: 0.6)

        // No progress timer is running (playback never started), so any rate
        // or clamp change below can only have come from the view's handlers.
        try runMain {
            playback.fretboard.sync(to: 1.0, isPlaying: true, rate: 1, at: Date())
        }
        pump(for: 0.2)
        try runMain { playback.setTempo(1.8) }
        pump(for: 0.4)
        XCTAssertEqual(playback.fretboard.clock.rate, 1.8, accuracy: 1e-9,
                       "the hosted view must hand tempo edits to the clock at once")
        XCTAssertGreaterThanOrEqual(playback.fretboard.clock.position, 1.0,
                                    "the fold keeps the interpolated point — no rewind to the tick")
        XCTAssertLessThan(playback.fretboard.clock.position, 2.0)

        // Arm a complete loop: the clock clamps extrapolation at its end.
        try runMain { playback.setLoopRange(start: 1.2, end: 3.4) }
        pump(for: 0.4)
        XCTAssertEqual(try XCTUnwrap(playback.fretboard.clock.loopEnd), 3.4, accuracy: 1e-9)

        // A pending "B without A" loops nothing, so it must clamp nothing.
        try runMain { playback.clearLoop() }
        pump(for: 0.4)
        XCTAssertNil(playback.fretboard.clock.loopEnd)
        try runMain { playback.seek(to: 1.0); playback.markLoopEnd() }
        pump(for: 0.4)
        XCTAssertEqual(try XCTUnwrap(playback.loopEnd), 1.0, accuracy: 1e-9, "the pending end is stored")
        XCTAssertNil(playback.fretboard.clock.loopEnd,
                     "an incomplete range never wraps, so the board must not pin")
        // Completing the range from an earlier position arms it — the clamp
        // arrives through the loopStart handler, not with the end itself.
        try runMain { playback.seek(to: 0.4); playback.markLoopStart() }
        pump(for: 0.4)
        XCTAssertTrue(playback.isLoopActive)
        XCTAssertEqual(try XCTUnwrap(playback.fretboard.clock.loopEnd), 1.0, accuracy: 1e-9,
                       "completing the range arms the clamp too")

        // Clearing disarms.
        try runMain { playback.clearLoop() }
        pump(for: 0.4)
        XCTAssertNil(playback.fretboard.clock.loopEnd)
    }

    // MARK: - Play-along

    /// AC wiring, play-along path: a run's expected notes reach the fretboard
    /// fretted with the tab's own rule, and a sync mid-run lights exactly the
    /// note sounding then. The view's `.onChange(of: model.elapsed)` handler
    /// cannot fire without a live microphone run (unmeasurable on this host —
    /// ban-if3.3 precedent), so that exact wire is covered by the model-side
    /// sync tests and the identical handler shape that is proven red/green in
    /// the player host above.
    @MainActor
    func testPlayAlongModelFretboardLightsExpectedNotes() throws {
        let url = try writeMIDI(to: "Imports/songs/fret-along-model.mid")
        let model = try runMain {
            let viewModel = PlayAlongViewModel(service: FakeFrettingService(url: url),
                                               soundFontURL: nil)
            await viewModel.load(midiFile: url)
            return viewModel
        }
        let expected = try XCTUnwrap(model.notes.first, "the fixture has expected notes")
        _ = expected
        XCTAssertFalse(model.fretboard.events.isEmpty,
                       "loading a run must feed the fretboard its fretted notes")
        XCTAssertEqual(model.fretboard.events.count, model.notes.count)

        // Mid first note: the lit set is exactly that note's fretted position,
        // derived through the same TablatureFretting rule the tab builder uses.
        model.fretboard.sync(to: 0.1, isPlaying: false, rate: 1, at: Date())
        let lit = positions(model.fretboard.frame(at: Date()))
        let fretted = try XCTUnwrap(
            TablatureFretting.bestPosition(forMIDI: model.notes[0].midiNote,
                                           tuning: model.fretboard.tuning))
        XCTAssertEqual(lit, Set(["\(fretted.string):\(fretted.fret)"]))

        // Past the last expected note nothing stays lit (release respected).
        let last = model.notes[model.notes.count - 1]
        model.fretboard.sync(to: last.start + last.duration + 0.1,
                             isPlaying: false, rate: 1, at: Date())
        XCTAssertTrue(model.fretboard.frame(at: Date()).markers.isEmpty)
    }
}

/// Minimal real-parse service: notes come from the actual CoreAudio MIDI path,
/// the run never starts, so no audio device or microphone is touched.
private actor FakeFrettingService: PlayAlongServicing {
    private let url: URL
    init(url: URL) { self.url = url }
    func notes(midiFileAt url: URL) async throws -> [PlayAlongNote] {
        try PlayAlongMIDI.notes(fileAt: url)
    }
    func start(midiFileAt url: URL, notes: [PlayAlongNote]?, exerciseID: Int64?,
               lessonID: Int64?, soundFontURL: URL?) async throws {}
    func snapshot() async -> PlayAlongSnapshot {
        PlayAlongSnapshot(score: .zero, elapsed: 0, duration: 0, isPlaying: false)
    }
    func finish() async -> PlayAlongScore { .zero }
    func cancel() async {}
    var errorMessage: String? { nil }
}
