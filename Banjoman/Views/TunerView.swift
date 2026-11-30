import SwiftUI

/// Full tuner interface with per-string visual feedback.
struct TunerView: View {
    @State private var viewModel = TunerViewModel()

    var body: some View {
        VStack(spacing: 0) {
            // Top: preset + controls
            tunerToolbar

            Divider()

            // Center: five string columns
            if let error = viewModel.errorMessage {
                errorBanner(error)
            }

            stringDisplayGrid

            Spacer()

            // Bottom: reference tone + concert pitch
            bottomControls
        }
        .background(Color(hex: "1E1E1E"))
        .task {
            await viewModel.startListening()
        }
        .onDisappear {
            viewModel.stopListening()
        }
    }

    // MARK: - Toolbar

    private var tunerToolbar: some View {
        HStack {
            Picker("Tuning", selection: Binding(
                get: { viewModel.selectedTuning },
                set: { viewModel.selectTuning($0) }
            )) {
                ForEach(Tuning.presets) { tuning in
                    Text(tuning.name).tag(tuning)
                }
            }
            .frame(width: 140)

            Divider().frame(height: 24)

            // Manual lock toggle
            manualLockPicker

            Spacer()

            // A4 slider
            Text("A4:")
                .foregroundColor(Color(hex: "9A9A9A"))
                .font(.caption)
            Slider(value: Binding(
                get: { viewModel.concertA4 },
                set: { viewModel.setConcertPitch($0) }
            ), in: 415...466)
                .frame(width: 120)
                .accessibilityLabel("Concert pitch A4")
                .accessibilityValue(TunerAccessibility.concertPitchValue(viewModel.concertA4))
            Text("\(Int(viewModel.concertA4)) Hz")
                .foregroundColor(Color(hex: "E6E6E6"))
                .font(.caption)
                .frame(width: 50)

            // Listening indicator (amber while a tone owns the room)
            Circle()
                .fill(viewModel.isTonePlaying ? Color(hex: "F5A623")
                      : viewModel.isListening ? Color(hex: "4CAF50") : Color(hex: "F44336"))
                .frame(width: 8, height: 8)
                .accessibilityLabel(
                    TunerAccessibility.listeningStatus(isListening: viewModel.isListening,
                                                       isTonePlaying: viewModel.isTonePlaying))
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(Color(hex: "2A2A2A"))
    }

    private var manualLockPicker: some View {
        HStack(spacing: 4) {
            Text("Manual:")
                .foregroundColor(Color(hex: "9A9A9A"))
                .font(.caption)
            Picker("", selection: Binding(
                get: { viewModel.manualLock ?? 0 },
                set: { viewModel.lockToString($0 == 0 ? nil : $0) }
            )) {
                Text("Auto").tag(0)
                ForEach(5...1, id: \.self) { n in
                    Text("Str \(n)").tag(n)
                }
            }
            .frame(width: 80)
            .accessibilityLabel("Manual string lock")
        }
    }

    // MARK: - String Grid

    private var stringDisplayGrid: some View {
        HStack(spacing: 24) {
            ForEach(viewModel.selectedTuning.strings.sorted(by: { $0.number > $1.number })) { banjoString in
                StringColumn(
                    banjoString: banjoString,
                    reading: viewModel.currentReading,
                    isLocked: viewModel.manualLock == banjoString.number,
                    isActive: viewModel.currentReading?.detectedString == banjoString.number,
                    concertA4: viewModel.concertA4
                )
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Tuner string display")
        .padding(.top, 40)
        .padding(.horizontal, 40)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: - Bottom

    private var bottomControls: some View {
        VStack(spacing: 12) {
            if viewModel.isTonePlaying, let number = viewModel.toneStringNumber,
               let string = viewModel.selectedTuning.strings.first(where: { $0.number == number }) {
                HStack(spacing: 6) {
                    Image(systemName: "speaker.wave.2.fill")
                    Text("Playing \(string.note)\(string.octave) reference tone "
                         + "(\(Int(viewModel.toneFrequency(for: string).rounded())) Hz) — "
                         + "mic muted until tone + 2s tail")
                }
                .font(.caption)
                .foregroundColor(Color(hex: "F5A623"))
            }

            HStack {
                Spacer()
                // Reference tone play/stop per string
                ForEach(viewModel.selectedTuning.strings.sorted(by: { $0.number > $1.number })) { s in
                    Button {
                        viewModel.toggleReferenceTone(for: s)
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: viewModel.toneStringNumber == s.number
                                  ? "stop.circle.fill" : "speaker.wave.2.circle")
                                .font(.system(size: 18))
                            Text("\(s.note)\(s.octave)")
                                .font(.caption2)
                                .foregroundColor(Color(hex: "E6E6E6"))
                            Text("\(Int(viewModel.toneFrequency(for: s).rounded())) Hz")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundColor(Color(hex: "9A9A9A"))
                        }
                    }
                    .buttonStyle(.plain)
                    .foregroundColor(Color(hex: "F5A623"))
                    .help("Play reference tone for string \(s.number) (\(s.note)\(s.octave))")
                    .accessibilityLabel(
                        TunerAccessibility.referenceToneButtonLabel(
                            for: s,
                            frequency: viewModel.toneFrequency(for: s),
                            isPlaying: viewModel.toneStringNumber == s.number))
                    Spacer()
                }
            }
        }
        .padding(.horizontal, 40)
        .padding(.bottom, 24)
    }

    private func errorBanner(_ msg: String) -> some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Color(hex: "FFC107"))
            Text(msg)
                .font(.caption)
                .foregroundColor(Color(hex: "E6E6E6"))
        }
        .padding(10)
        .background(Color(hex: "2A2A2A"))
    }
}

// MARK: - String Column

private struct StringColumn: View {
    let banjoString: BanjoString
    let reading: PitchReading?
    let isLocked: Bool
    let isActive: Bool
    let concertA4: Double

    // ban-if3.4: honor System Settings → Accessibility → Reduce Motion.
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var centsOffset: Double {
        guard let r = reading, r.detectedString == banjoString.number else { return 0 }
        let target = banjoString.adjustedFrequency(a4: concertA4)
        return 1200 * log2(r.frequency / target)
    }

    private var zone: TunerAccessibility.Zone {
        .forCents(centsOffset, isActive: isActive)
    }

    private var needleColor: Color {
        switch zone {
        case .inactive: return Color(hex: "9A9A9A")
        case .inTune: return Color(hex: "4CAF50")
        case .near: return Color(hex: "FFC107")
        case .out: return Color(hex: "F44336")
        }
    }

    private var label: String {
        banjoString.number == 5 ? "5th" : "\(banjoString.number)"
    }

    var body: some View {
        VStack(spacing: 12) {
            // String label
            Text(label)
                .font(.caption)
                .foregroundColor(Color(hex: "9A9A9A"))

            // Target note
            Text("\(banjoString.note)\(banjoString.octave)")
                .font(.system(size: 28, weight: .bold, design: .rounded))
                .foregroundColor(isLocked ? Color(hex: "F5A623") : Color(hex: "E6E6E6"))

            // Needle / meter
            ZStack {
                // Track
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color(hex: "2A2A2A"))
                    .frame(width: 60, height: 200)

                // Cents indicator
                VStack(spacing: 0) {
                    Rectangle().fill(Color(hex: "F44336").opacity(0.3))
                        .frame(height: 20)
                    Rectangle().fill(Color(hex: "FFC107").opacity(0.3))
                        .frame(height: 40)
                    Rectangle().fill(Color(hex: "4CAF50").opacity(0.5))
                        .frame(height: 80)
                    Rectangle().fill(Color(hex: "FFC107").opacity(0.3))
                        .frame(height: 40)
                    Rectangle().fill(Color(hex: "F44336").opacity(0.3))
                        .frame(height: 20)
                }
                .frame(width: 60)

                // Needle
                RoundedRectangle(cornerRadius: 2)
                    .fill(needleColor)
                    .frame(width: 56, height: 3)
                    .offset(y: needleOffset)
                    .animation(TunerAccessibility.needleAnimation(reduceMotion: reduceMotion),
                               value: needleOffset)
            }

            // Cents label
            if isActive {
                Text(centsLabel)
                    .font(.system(size: 18, weight: .medium, design: .monospaced))
                    .foregroundColor(needleColor)
            } else {
                Text("—")
                    .font(.system(size: 18, weight: .medium, design: .monospaced))
                    .foregroundColor(Color(hex: "9A9A9A"))
            }
        }
        .frame(width: 80)
        // ban-if3.4: one VoiceOver element per column, e.g.
        // "String 3, G3, target 196 hertz. +12 cents, out of tune."
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(TunerAccessibility.stringColumnLabel(
            for: banjoString, concertA4: concertA4, isLocked: isLocked))
        .accessibilityValue(TunerAccessibility.stringColumnValue(
            cents: isActive ? centsOffset : nil, zone: zone))
        .accessibilityAddTraits(isActive ? .isSelected : [])
    }

    private var needleOffset: CGFloat {
        let clamped = max(-50, min(50, centsOffset))
        // Map -50…+50 → -90…+90 (top to bottom of 200pt track)
        return clamped * 1.8
    }

    private var centsLabel: String {
        let v = Int(centsOffset.rounded())
        return "\(v >= 0 ? "+" : "")\(v)¢"
    }
}

// MARK: - Color Helper

extension Color {
    init(hex: String) {
        let hex = hex.trimmingCharacters(in: .alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: hex).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255
        let g = Double((int >> 8) & 0xFF) / 255
        let b = Double(int & 0xFF) / 255
        self.init(red: r, green: g, blue: b)
    }
}

#Preview {
    TunerView()
}