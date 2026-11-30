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

                    MiniTabPreview(notes: playback.currentTrack?.title ?? "no track",
                                   lineCount: 5,
                                   showsLabel: true)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)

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
