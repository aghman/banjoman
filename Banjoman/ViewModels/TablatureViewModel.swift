import Foundation
import SwiftUI

/// Palette for the tab renderer, taken from the app theme
/// (ARCHITECTURE.md "Color Palette"). Kept as a value so the view model can be
/// tested without a view, and so a later bead can ship a light theme by
/// handing the renderer a different `TablatureTheme`.
struct TablatureTheme: Equatable {

    /// Staff background — `BG dark`.
    let background: Color
    /// Panel behind the staff — `BG panel`.
    let panel: Color
    /// Tab lines and fret wires — `Primary`.
    let string: Color
    /// Fret numbers not currently sounding — `Text dim`.
    let glyph: Color
    /// The note under the playhead — `Accent`.
    let activeGlyph: Color
    /// Bar lines.
    let barLine: Color
    /// Playhead.
    let playhead: Color
    /// Playable-position marker on the 5th (drone) string.
    let droneMarker: Color

    /// The wood/amber dark theme the app ships with.
    static let dark = TablatureTheme(
        background: Color(hex: "1E1E1E"),
        panel: Color(hex: "2A2A2A"),
        string: Color(hex: "8B5A2B"),
        glyph: Color(hex: "9A9A9A"),
        activeGlyph: Color(hex: "F5A623"),
        barLine: Color(hex: "9A9A9A").opacity(0.35),
        playhead: Color(hex: "F5A623"),
        droneMarker: Color(hex: "E6E6E6"))
}

/// State behind the scrolling tablature (ban-3pc.1).
///
/// Owns the fretted document for one track and the scroll position derived from
/// playback. It reads the playhead from `PlaybackViewModel` rather than owning
/// a clock, so tab, audio and the transport bar can never drift apart: seek in
/// any view and the tab follows, because they all read the same model.
///
/// Loading parses MIDI off the main actor (`MIDILoader` → CoreAudio) so opening
/// a long tune cannot stall the transport, and a stale parse can never publish
/// a document for a track the user has since switched away from.
@MainActor
@Observable
final class TablatureViewModel {

    // MARK: - Published state

    /// Fretted tab for the current track; `nil` until it loads.
    private(set) var document: TablatureDocument?
    /// Track the document belongs to, so tests and the view can tell a stale
    /// load from the current one.
    private(set) var loadedTrackID: Int64?
    private(set) var isLoading = false
    /// Real failure (unreadable file). Rendered in red, like the player's.
    private(set) var errorMessage: String?
    /// Neutral notice for tracks tab cannot render yet, e.g. a `.gp5` row:
    /// an unsupported format is not a failure. Mirrors `previewNotice` on
    /// `PlaybackViewModel` (ban-9af.7 review MINOR).
    private(set) var notice: String?
    /// Playhead the tab is scrolled to, seconds.
    private(set) var position: TimeInterval = 0
    /// Left edge of the visible window, seconds. Kept so the view can expose
    /// and test the scroll without re-deriving it.
    private(set) var scrollOrigin: TimeInterval = 0
    /// Manual scroll-off: `false` freezes the window where the user left it.
    private(set) var isFollowing = true

    // MARK: - Configuration

    /// Tuning used for fretting. Changing it re-frets the current file.
    var tuning: Tuning = .openG {
        didSet { if oldValue != tuning, hasLoadedFile { reloadForTuningChange() } }
    }

    /// Theme colors for the renderer.
    var theme: TablatureTheme = .dark

    /// Horizontal scroll speed and string geometry.
    var layout = TablatureLayout()

    /// Scroll anchoring rule.
    var scroll = TablatureScroll()

    // MARK: - Private

    private let documentsDirectory: URL
    /// Last viewport width the renderer reported, so `currentFrame()` and
    /// `setFollowing` can recompute without a view in hand.
    private var lastViewportWidth: Double = 600
    /// Last file we parsed, so a tuning change can rebuild without a re-pick.
    private var lastFileURL: URL?
    /// Guards against a slow parse publishing after a newer load or a stop.
    private var loadToken = 0

    init(documentsDirectory: URL? = nil) {
        // `PlaybackViewModel` force-unwraps the same lookup; a tab model that
        // crashed because a container was unavailable would take the player with
        // it, so this one falls back to the temporary directory instead.
        self.documentsDirectory = documentsDirectory
            ?? FileManager.default.urls(for: .documentDirectory, in: .userDomainMask).first
            ?? URL(fileURLWithPath: NSTemporaryDirectory(), isDirectory: true)
    }

    /// `true` once a file has been read, so a tuning change knows there is
    /// something to re-fret.
    private var hasLoadedFile: Bool { lastFileURL != nil }

    /// The absolute URL for a track's stored relative path, or `nil` when it
    /// would land outside the Documents folder.
    ///
    /// `appendingPathComponent` happily resolves `../`, and the value comes from
    /// a database row; standardizing and checking the prefix is what keeps the
    /// tab reader inside the library folder if a row is ever edited by hand or
    /// arrives from a synced store. The check runs after symlink resolution
    /// (ban-3pc.1 round-4 review, MINOR): a path can be lexically inside the
    /// folder and still be a link that points out of it, and
    /// `standardizedFileURL` only folds `..` textually.
    private func resolvedURL(for track: Track) -> URL? {
        let root = documentsDirectory
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let candidate = root
            .appendingPathComponent(track.filePath)
            .standardizedFileURL
            .resolvingSymlinksInPath()
        let basePath = root.path.hasSuffix("/") ? root.path : root.path + "/"
        guard candidate.path.hasPrefix(basePath) else { return nil }
        return candidate
    }

    // MARK: - Load

    /// Builds the tab for `track`, resolving its path the same way
    /// `PlaybackViewModel` does.
    func load(track: Track) async {
        guard let fileURL = resolvedURL(for: track) else {
            // A row whose path escapes Documents (tampered or synced DB) is not
            // something the tab reader will open. `LibraryFileStore` only ever
            // writes `Imports/<sha>.<ext>`, so this is defense in depth, not a
            // live traversal.
            clear()
            loadedTrackID = track.id
            errorMessage = "Tab file path is not inside the library folder."
            return
        }

        guard track.fileType == .midi else {
            // Only MIDI has a note-event path today; the TEF/GP parsers carry
            // no note model yet. Say so instead of showing an empty staff.
            // `clear()` first: it also retires the load token, so a parse that
            // started for the previously selected MIDI file cannot publish
            // behind this track's notice.
            let format = track.fileType.rawValue.uppercased()
            clear()
            loadedTrackID = track.id
            notice = "\(format) tab is not available yet."
            return
        }

        loadedTrackID = track.id
        notice = nil
        await load(fileURL: fileURL)
    }

    /// Parses and frets a MIDI file at an absolute path.
    ///
    /// Reading and fretting run off the main actor: a 400-note tune is a few
    /// thousand CoreAudio events, and the transport must stay responsive while
    /// they are counted. That also gives `clear()` a real window to land, which
    /// is what the token guard below is for.
    func load(fileURL: URL) async {
        loadToken += 1
        let token = loadToken
        isLoading = true
        errorMessage = nil
        notice = nil

        // Only Sendable values cross into the task: the tuning travels by name
        // so no `Tuning` instance has to be assumed thread-safe.
        let tuningName = tuning.name
        let parsed: Result<TablatureDocument, Error> = await Task.detached(
            priority: .userInitiated
        ) {
            Result { try Self.parseDocument(url: fileURL, tuningName: tuningName) }
        }.value

        // A newer load, or a stop, superseded this one while CoreAudio worked.
        // The winner owns `isLoading`, so this returns without touching it.
        guard token == loadToken else { return }
        isLoading = false
        lastFileURL = fileURL

        switch parsed {
        case .success(let document):
            self.document = document
            // Re-anchor on the playhead the view last reported rather than
            // snapping back to 0: the user may have scrubbed while this file was
            // parsing, and a tab that jumps to the top under a stopped playhead
            // is wrong in a way that is invisible until you look.
            resyncScroll()
        case .failure(let error):
            document = nil
            errorMessage = "Tab could not be read: \(error.localizedDescription)"
        }
    }

    /// Recomputes the scroll window for the playhead already on record.
    private func resyncScroll() {
        guard isFollowing, let document else { return }
        scrollOrigin = scroll.origin(
            forTime: position,
            viewportSeconds: layout.seconds(forWidth: lastViewportWidth),
            duration: document.duration)
    }

    /// Reads and frets a file away from the main actor. The bounded read lives in
    /// `TablatureDocument.midi(fileAt:)`, so the bytes are capped as they are
    /// read rather than after the whole file is in memory.
    nonisolated private static func parseDocument(
        url: URL,
        tuningName: String
    ) throws -> TablatureDocument {
        let tuning = Tuning.presets.first {
            $0.name.caseInsensitiveCompare(tuningName) == .orderedSame
        } ?? .openG
        return try TablatureDocument.midi(fileAt: url, tuning: tuning)
    }

    /// Re-frets the same file after a tuning change.
    private func reloadForTuningChange() {
        guard let lastFileURL else { return }
        Task { await load(fileURL: lastFileURL) }
    }

    // MARK: - Playback sync

    /// Scrolls to the playhead.
    ///
    /// Called from `PlaybackViewModel.position` (via `TrackPlayerView`) during
    /// playback and on every seek, which is the "scroll follows seek"
    /// requirement. With following off the playhead still moves but the window
    /// stays put, so a reader can study a bar while the tune plays.
    func sync(to position: TimeInterval, viewportWidth: Double) {
        self.position = position
        lastViewportWidth = viewportWidth
        guard isFollowing, let document else { return }
        scrollOrigin = scroll.origin(
            forTime: position,
            viewportSeconds: layout.seconds(forWidth: viewportWidth),
            duration: document.duration)
    }

    /// The frame the renderer draws, from the model's own synced state.
    ///
    /// One path only: `sync(to:viewportWidth:)` is what moves `position` and
    /// `scrollOrigin`, and this renders exactly those values, so the scroll a
    /// test asserts on is the scroll the user sees.
    func currentFrame() -> TablatureFrame {
        guard let document else {
            return Self.emptyFrame(layout: layout)
        }
        // Following off means the user parked the window: keep its origin and
        // let the playhead travel across the visible staff instead.
        return scroll.frame(
            for: document,
            time: position,
            viewportWidth: lastViewportWidth,
            layout: layout,
            frozenOrigin: isFollowing ? nil : scrollOrigin)
    }

    /// Empty staff: the view still draws five lines when nothing is loaded.
    static func emptyFrame(layout: TablatureLayout) -> TablatureFrame {
        TablatureFrame(
            playheadX: layout.stringLabelGutter,
            droneStartX: layout.stringLabelGutter + layout.droneStartInset,
            height: layout.height,
            stringLines: (1...TablatureDocument.droneString).reversed().map {
                layout.y(forString: $0)
            },
            barLines: [],
            glyphs: [],
            originSeconds: 0)
    }

    // MARK: - Transport-adjacent controls

    /// Toggles live following. Returning to `true` re-centres on the playhead
    /// using the width the renderer last reported, since the model has no view
    /// to ask.
    func setFollowing(_ following: Bool) {
        isFollowing = following
        if following { sync(to: position, viewportWidth: lastViewportWidth) }
    }

    /// Frees the document, e.g. when the player stops.
    func clear() {
        loadToken += 1
        document = nil
        loadedTrackID = nil
        lastFileURL = nil
        isLoading = false
        errorMessage = nil
        notice = nil
        resetScroll()
    }

    private func resetScroll() {
        position = 0
        scrollOrigin = 0
    }
}
