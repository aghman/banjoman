import SwiftUI

/// Full player view (ban-9af.7): opened from the library (double-click a row
/// or "Open Player") with the track the preview pane loaded.
///
/// Layout only, per the architecture rule — transport, progress seek, tempo
/// 0.5–2.0× and the loop range all run through the app-owned
/// `PlaybackViewModel` that was injected at launch. Because this view and the
/// preview pane bind to the *same* model instance, a play, pause, seek or
/// loop made in either view is immediately reflected in the other.
struct TrackPlayerView: View {
    let playback: PlaybackViewModel
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    nowPlaying

                    TablatureView(tablature: playback.tablature, playback: playback)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)

                    // Fretboard (ban-3pc.2): lit positions are the tab's own
                    // fretted notes; the change handlers are the only sync
                    // path. Deleting them makes the hosted fretboard tests fail.
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Fretboard")
                            .font(.caption)
                            .foregroundColor(Color(hex: "9A9A9A"))
                        FretboardView(fretboard: playback.fretboard,
                                      isLive: playback.isPlaying)
                            .frame(height: 150)
                            .onChange(of: playback.position) { _, newValue in
                                playback.fretboard.sync(
                                    to: newValue,
                                    isPlaying: playback.isPlaying,
                                    rate: playback.tempo)
                            }
                            .onChange(of: playback.tempo) { _, newRate in
                                // Tempo changes publish no position: without
                                // this the clock extrapolates at the old rate
                                // until the next 0.1 s tick (ban-x1n).
                                playback.fretboard.setRate(newRate)
                            }
                            .onChange(of: playback.loopStart) { _, _ in syncLoopClamp() }
                            .onChange(of: playback.loopEnd) { _, _ in syncLoopClamp() }
                            .onChange(of: playback.tablature.document) { _, document in
                                playback.fretboard.load(document: document)
                            }
                            .onAppear {
                                // Adopt whatever state the models already hold:
                                // the document can arrive before this view is
                                // hosted (tab parses while the player was away),
                                // and a change handler cannot deliver a value
                                // that changed pre-appearance. Verified: with
                                // these three handlers removed the hosted test
                                // fails (0 events, clock pinned at 0.0).
                                playback.fretboard.load(document: playback.tablature.document)
                                playback.fretboard.sync(
                                    to: playback.position,
                                    isPlaying: playback.isPlaying,
                                    rate: playback.tempo)
                                syncLoopClamp()
                            }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    PlaybackControlsView(model: playback)
                        .frame(maxWidth: 560)

                    if let message = playback.errorMessage {
                        Text(message)
                            .font(.caption)
                            .foregroundColor(Color(hex: "F44336"))
                    }
                }
                .padding(24)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(hex: "1E1E1E"))
        .accessibilityIdentifier("trackPlayer")
        .onAppear {
            playback.markPlayerPresented()
            playback.loadSoundFont()
        }
    }

    // MARK: - Fretboard sync (ban-x1n)

    /// Pushes the loop boundary into the fretboard clock, and only when the
    /// range is complete: a pending "B without A" is stored for the next mark
    /// but never loops, so it must not clamp extrapolation either (the wrap
    /// itself stays `PlaybackViewModel.tickProgress`'s job — loop exactness is
    /// ban-9af.7).
    private func syncLoopClamp() {
        playback.fretboard.setLoopEnd(playback.isLoopActive ? playback.loopEnd : nil)
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 12) {
            Button {
                dismiss()
            } label: {
                Label("Library", systemImage: "chevron.left")
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "F5A623"))
            .accessibilityIdentifier("player.back")

            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: playback.currentTrack?.title ?? "Full Player")
                    .font(.headline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                    .lineLimit(1)
                if let artist = playback.currentTrack?.artist, !artist.isEmpty {
                    Text(artist)
                        .font(.subheadline)
                        .foregroundColor(Color(hex: "9A9A9A"))
                        .lineLimit(1)
                }
            }

            Spacer()

            Text(PlaybackControlsView.formatTime(playback.duration))
                .font(.callout.monospacedDigit())
                .foregroundColor(Color(hex: "9A9A9A"))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    // MARK: - Now playing

    @ViewBuilder
    private var nowPlaying: some View {
        if let track = playback.currentTrack {
            HStack(spacing: 16) {
                playerStat("Tuning", track.tuning ?? "—")
                playerStat("Difficulty", track.difficulty.map(String.init) ?? "—")
                playerStat("Format", track.fileType.rawValue.uppercased())
                playerStat("Tempo", "\(Int(playback.tempo * 100))%")
            }
        } else {
            Text("No track loaded — pick one in the library.")
                .foregroundColor(Color(hex: "9A9A9A"))
        }
    }

    private func playerStat(_ label: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
            Text(value)
                .font(.body.monospacedDigit())
                .foregroundColor(Color(hex: "E6E6E6"))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(10)
        .background(Color(hex: "2A2A2A"))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

#Preview {
    TrackPlayerView(playback: PlaybackViewModel())
        .frame(width: 720, height: 560)
}
