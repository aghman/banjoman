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
}
