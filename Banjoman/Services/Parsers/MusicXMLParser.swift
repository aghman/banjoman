import Foundation

/// Summary of a MusicXML file parsed with Foundation's SAX parser.
/// Only the fields needed by the import pipeline are populated; tempo,
/// tuning and title are best-effort and may be `nil`.
public struct MusicXMLSummary: Sendable, Equatable {
    public let title: String?
    public let measureCount: Int
    public let noteCount: Int
    public let tempo: Double?
    public let tuning: String?

    public init(
        title: String? = nil,
        measureCount: Int = 0,
        noteCount: Int = 0,
        tempo: Double? = nil,
        tuning: String? = nil
    ) {
        self.title = title
        self.measureCount = measureCount
        self.noteCount = noteCount
        self.tempo = tempo
        self.tuning = tuning
    }
}

/// Errors that can arise while parsing MusicXML.
public enum MusicXMLError: LocalizedError, Equatable {
    case unreadable(name: String, reason: String)
    case unsupportedCompression(name: String)

    public var errorDescription: String? {
        switch self {
        case .unreadable(let name, let reason):
            return "“\(name)” could not be read as MusicXML: \(reason)"
        case .unsupportedCompression(let name):
            return "“\(name)” is a compressed .mxl file; decompression is not implemented"
        }
    }
}

/// SAX parser for MusicXML using Foundation's `XMLParser`.
/// Produces a `MusicXMLSummary` with measure and note counts and best-effort
/// metadata. The parser is deliberately small: it counts `<measure>` and `<note>`
/// elements, extracts `<work-title>` and tempo from `<sound tempo=\"…\">`.
public enum MusicXMLParser {

    public static func analyze(data: Data, name: String) throws -> MusicXMLSummary {
        // Very small heuristic for compressed .mxl (ZIP). If detected, report unsupported.
        if name.lowercased().hasSuffix(".mxl") && data.starts(with: [0x50, 0x4B]) {
            throw MusicXMLError.unsupportedCompression(name: name)
        }

        let parser = XMLParser(data: data)
        let delegate = ParserDelegate()
        parser.delegate = delegate

        guard parser.parse() else {
            let reason = parser.parserError?.localizedDescription ?? "unknown parse error"
            throw MusicXMLError.unreadable(name: name, reason: reason)
        }
        return delegate.summary
    }

    // MARK: - Private delegate

    private final class ParserDelegate: NSObject, XMLParserDelegate {
        private var currentElement = ""
        private var title: String?
        private var measureCount = 0
        private var noteCount = 0
        private var tempo: Double?
        private var elementStack: [String] = []

        var summary: MusicXMLSummary {
            MusicXMLSummary(
                title: title,
                measureCount: measureCount,
                noteCount: noteCount,
                tempo: tempo,
                tuning: nil
            )
        }

        func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String : String] = [:]) {
            elementStack.append(elementName)
            currentElement = elementName

            if elementName == "measure" {
                measureCount += 1
            } else if elementName == "note" {
                noteCount += 1
            } else if elementName == "sound", let tempoStr = attributeDict["tempo"], let bpm = Double(tempoStr) {
                // first tempo wins
                if tempo == nil { tempo = bpm }
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            let trimmed = string.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { return }
            if elementStack.last == "work-title" || elementStack.last == "movement-title" {
                if title == nil || title?.isEmpty == true {
                    title = (title ?? "") + trimmed
                } else {
                    title! += trimmed
                }
            }
        }

        func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
            if !elementStack.isEmpty { elementStack.removeLast() }
            currentElement = elementStack.last ?? ""
        }
    }
}
