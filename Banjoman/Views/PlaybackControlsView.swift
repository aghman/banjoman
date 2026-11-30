import SwiftUI

/// Play/Pause/Stop controls for MIDI playback.
/// Renders tempo slider, progress bar, and loop controls.
struct PlaybackControlsView: View {
    /// App-owned model. When supplied the controls drive it, so the time played
    /// can be logged to the practice log when playback stops (ban-02f.4).
    /// Without one the view keeps a private model, as before.
    var model: PlaybackViewModel? = nil
    @State private var localModel = PlaybackViewModel()

    private var viewModel: PlaybackViewModel { model ?? localModel }

    var body: some View {
        VStack(spacing: 12) {
            trackInfo

            progressBar

            transportControls

            tempoControl

            loopSection
        }
        .padding(16)
        .background(Color(hex: "2A2A2A"))
        .cornerRadius(12)
        .onAppear {
            viewModel.loadSoundFont()
        }
    }

    // MARK: - Track info

    @ViewBuilder
    private var trackInfo: some View {
        if let track = viewModel.currentTrack {
            VStack(spacing: 2) {
                Text(track.title)
                    .font(.headline)
                    .foregroundColor(Color(hex: "E6E6E6"))
                if let artist = track.artist {
                    Text(artist)
                        .font(.subheadline)
                        .foregroundColor(Color(hex: "9A9A9A"))
                }
            }
        } else {
            Text("No track loaded")
                .foregroundColor(Color(hex: "9A9A9A"))
                .font(.body)
        }
    }

    // MARK: - Progress

    private var progressBar: some View {
        VStack(spacing: 4) {
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    RoundedRectangle(cornerRadius: 3)
                        .fill(Color(hex: "1E1E1E"))
                        .frame(height: 6)

                    if case .playing(let pos, let dur) = viewModel.state,
                       dur > 0 {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(hex: "F5A623"))
                            .frame(width: geo.size.width * (pos / dur), height: 6)
                            .animation(.linear(duration: 0.1), value: pos)
                    }

                    if case .paused(let pos, let dur) = viewModel.state,
                       dur > 0 {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color(hex: "9A9A9A"))
                            .frame(width: geo.size.width * (pos / dur), height: 6)
                    }
                }
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onEnded { value in
                            let dur = duration
                            guard dur > 0 else { return }
                            let ratio = value.location.x / geo.size.width
                            viewModel.seek(to: ratio * dur)
                        }
                )
            }
            .frame(height: 6)

            HStack {
                Text(formatTime(currentPosition))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(Color(hex: "9A9A9A"))
                Spacer()
                Text(formatTime(duration))
                    .font(.caption.monospacedDigit())
                    .foregroundColor(Color(hex: "9A9A9A"))
            }
        }
    }

    // MARK: - Transport

    private var transportControls: some View {
        HStack(spacing: 24) {
            Button {
                viewModel.stop()
            } label: {
                Image(systemName: "stop.fill")
                    .font(.title2)
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "E6E6E6"))
            .disabled(!hasTrack())

            Button {
                viewModel.togglePlayPause()
            } label: {
                Image(systemName: playPauseIcon)
                    .font(.system(size: 32))
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "F5A623"))
            .disabled(!hasTrack())
            .keyboardShortcut(.space, modifiers: [])
        }
    }

    // MARK: - Tempo

    private var tempoControl: some View {
        HStack {
            Image(systemName: "tortoise.fill")
                .foregroundColor(Color(hex: "9A9A9A"))
                .font(.caption)

            Slider(value: Binding(
                get: { viewModel.tempo },
                set: { viewModel.setTempo($0) }
            ), in: 0.5...2.0, step: 0.05)
                .disabled(!hasTrack())

            Image(systemName: "hare.fill")
                .foregroundColor(Color(hex: "9A9A9A"))
                .font(.caption)

            Text("\(Int(viewModel.tempo * 100))%")
                .font(.caption.monospacedDigit())
                .foregroundColor(Color(hex: "E6E6E6"))
                .frame(width: 40)
        }
    }

    // MARK: - Loop

    private var loopSection: some View {
        HStack {
            Button {
                viewModel.clearLoop()
            } label: {
                Image(systemName: "repeat.circle")
            }
            .buttonStyle(.plain)
            .foregroundColor(Color(hex: "9A9A9A"))
            .disabled(!hasTrack())

            Text("Loop")
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))
        }
    }

    // MARK: - Helpers

    private var playPauseIcon: String {
        switch viewModel.state {
        case .playing: return "pause.circle.fill"
        case .paused, .stopped: return "play.circle.fill"
        case .idle: return "play.circle"
        }
    }

    private var currentPosition: TimeInterval {
        switch viewModel.state {
        case .playing(let pos, _), .paused(let pos, _): return pos
        default: return 0
        }
    }

    private var duration: TimeInterval {
        switch viewModel.state {
        case .playing(_, let dur), .paused(_, let dur): return dur
        default: return 0
        }
    }

    private func hasTrack() -> Bool {
        viewModel.currentTrack != nil
    }

    private func formatTime(_ t: TimeInterval) -> String {
        let m = Int(t) / 60
        let s = Int(t) % 60
        return String(format: "%d:%02d", m, s)
    }
}

#Preview {
    PlaybackControlsView()
        .frame(width: 400)
        .padding()
}