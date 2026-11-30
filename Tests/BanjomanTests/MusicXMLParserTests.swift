import XCTest
@testable import Banjoman

final class MusicXMLParserTests: XCTestCase {

    func testParsesSimpleScore() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <score-partwise version="3.1">
          <work><work-title>Test Tune</work-title></work>
          <part-list><score-part id="P1"><part-name>Banjo</part-name></score-part></part-list>
          <part id="P1">
            <measure number="1">
              <note><pitch><step>C</step><octave>4</octave></pitch><duration>1</duration></note>
              <note><pitch><step>D</step><octave>4</octave></pitch><duration>1</duration></note>
            </measure>
            <measure number="2">
              <note><rest/><duration>1</duration></note>
              <note><pitch><step>E</step><octave>4</octave></pitch><duration>1</duration></note>
            </measure>
          </part>
        </score-partwise>
        """
        let data = Data(xml.utf8)
        let summary = try MusicXMLParser.analyze(data: data, name: "test.musicxml")
        XCTAssertEqual(summary.title, "Test Tune")
        XCTAssertEqual(summary.measureCount, 2)
        XCTAssertEqual(summary.noteCount, 4)
        XCTAssertNil(summary.tempo)
    }

    func testParsesTempoFromSound() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <score-partwise>
          <part id="P1">
            <measure number="1">
              <direction><direction-type><metronome><per-minute><beat-unit>4</beat-unit><beat-type>4</beat-type><per-minute>120</per-minute></beat-unit></per-minute></metronome></direction-type></direction>
              <note><pitch><step>A</step><octave>4</octave></pitch></note>
            </measure>
          </part>
        </score-partwise>
        """
        // Also test explicit sound tempo attribute
        let xmlWithSound = """
        <?xml version="1.0" encoding="UTF-8"?>
        <score-partwise>
          <part id="P1">
            <measure number="1">
              <sound tempo="88"/>
              <note><pitch><step>A</step><octave>4</octave></pitch></note>
            </measure>
          </part>
        </score-partwise>
        """
        let data = Data(xmlWithSound.utf8)
        let summary = try MusicXMLParser.analyze(data: data, name: "tempo.musicxml")
        XCTAssertEqual(summary.measureCount, 1)
        XCTAssertEqual(summary.noteCount, 1)
        XCTAssertEqual(summary.tempo, 88)
    }

    func testUnreadableXMLThrows() {
        let data = Data("not xml".utf8)
        XCTAssertThrowsError(try MusicXMLParser.analyze(data: data, name: "bad.xml")) { error in
            guard case MusicXMLError.unreadable = error else {
                XCTFail("Expected unreadable error")
                return
            }
        }
    }

    func testCompressedMxlUnsupported() throws {
        // ZIP magic bytes
        var data = Data([0x50, 0x4B, 0x03, 0x04])
        data.append(Data("dummy".utf8))
        XCTAssertThrowsError(try MusicXMLParser.analyze(data: data, name: "score.mxl")) { error in
            guard case MusicXMLError.unsupportedCompression = error else {
                XCTFail("Expected unsupportedCompression error")
                return
            }
        }
    }
}
