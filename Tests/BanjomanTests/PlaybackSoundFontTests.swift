import XCTest
import AVFoundation
@testable import Banjoman

final class PlaybackSoundFontTests: XCTestCase {

    func testSoundFontResolvedAndAVMIDIPlayerLoads() throws {
        // Resolve SoundFont using the same lookup strategy as PlaybackViewModel
        let sfURL = Bundle.module.url(forResource: "GeneralUser GS", withExtension: "sf2")
            ?? Bundle.main.url(forResource: "GeneralUser GS", withExtension: "sf2")
        XCTAssertNotNil(sfURL, "SoundFont should be resolvable via Bundle.module or Bundle.main")
        XCTAssertTrue(FileManager.default.fileExists(atPath: sfURL!.path), "SoundFont file must exist on disk")

        // Create a minimal MIDI file (format 0, 96 PPQ, one quarter-note middle C at 120 BPM)
        let midiBytes: [UInt8] = [
            0x4D,0x54,0x68,0x64, 0x00,0x00,0x00,0x06, 0x00,0x00, 0x00,0x01, 0x00,0x60,
            0x4D,0x54,0x72,0x6B, 0x00,0x00,0x00,0x0C, 0x00,0x90,0x3C,0x40, 0x60,0x80,0x3C,0x40, 0x00,0xFF,0x2F,0x00
        ]
        let midiData = Data(midiBytes)
        let tempURL = FileManager.default.temporaryDirectory.appendingPathComponent("test_minimal.mid")
        try midiData.write(to: tempURL)
        defer { try? FileManager.default.removeItem(at: tempURL) }

        // Instantiate AVMIDIPlayer with the bundled SoundFont
        let player = try AVMIDIPlayer(contentsOf: tempURL, soundBankURL: sfURL!)
        XCTAssertNotNil(player, "AVMIDIPlayer should be created successfully")
        // Duration should be non-zero for the minimal file
        XCTAssertGreaterThan(player.duration, 0, "Player duration should be > 0")
    }

    func testSoundFontRendersNonSilentOutput() throws {
        // Resolve SoundFont using same lookup as app
        let sfURL = Bundle.module.url(forResource: "GeneralUser GS", withExtension: "sf2")
            ?? Bundle.main.url(forResource: "GeneralUser GS", withExtension: "sf2")
        XCTAssertNotNil(sfURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: sfURL!.path))

        let engine = AVAudioEngine()
        let sampler = AVAudioUnitSampler()
        engine.attach(sampler)
        engine.connect(sampler, to: engine.mainMixerNode, format: nil)

        // Load General MIDI Piano (program 0) from the bundled SoundFont
        try sampler.loadSoundBankInstrument(at: sfURL!, program: 0, bankMSB: UInt8(kAUSampler_DefaultMelodicBankMSB), bankLSB: UInt8(kAUSampler_DefaultBankLSB))

        let format = AVAudioFormat(standardFormatWithSampleRate: 44_100, channels: 2)!
        try engine.enableManualRenderingMode(.offline, format: format, maximumFrameCount: 4096)
        try engine.start()

        // Trigger a middle C note
        sampler.startNote(UInt8(60), withVelocity: UInt8(100), onChannel: 0)

        // Render audio
        let totalFrames = AVAudioFrameCount(4096)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: totalFrames)!
        buffer.frameLength = totalFrames
        let status = try engine.renderOffline(totalFrames, to: buffer)
        XCTAssertNotEqual(status, .error)
        XCTAssertGreaterThan(buffer.frameLength, 0)

        // Compute RMS and peak
        let channelData = buffer.floatChannelData!
        var sumSquares: Float = 0
        var peak: Float = 0
        let frames = Int(buffer.frameLength)
        for ch in 0..<Int(format.channelCount) {
            let data = channelData[ch]
            for i in 0..<frames {
                let sample = data[i]
                sumSquares += sample * sample
                if abs(sample) > peak { peak = abs(sample) }
            }
        }
        let totalSamples = Float(frames * Int(format.channelCount))
        let rms = sqrt(sumSquares / totalSamples)

        // Assert non-silence
        XCTAssertGreaterThan(rms, 0.0005, "Rendered audio RMS is too low – SoundFont produced silence")
        XCTAssertGreaterThan(peak, 0.001, "Peak amplitude too low – SoundFont produced silence")

        sampler.stopNote(UInt8(60), onChannel: 0)
    }
}
