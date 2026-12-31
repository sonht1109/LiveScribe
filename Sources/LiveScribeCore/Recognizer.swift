import CTinyASR
import Foundation

package struct AppError: Error, CustomStringConvertible {
    package let description: String
    package init(_ text: String) { description = text }
}

package struct Word: Decodable {
    package let text: String
    package let start: Double
    package let end: Double
    package let join: Bool?

    func shifted(by seconds: Double) -> Word {
        Word(text: text, start: start + seconds, end: end + seconds, join: join)
    }
}

package struct Event: Decodable {
    package let type: String
    package let words: [Word]?
    package let open: [Word]?
    package let tail: [Word]?

    func shifted(by seconds: Double) -> Event {
        func move(_ words: [Word]?) -> [Word]? { words?.map { $0.shifted(by: seconds) } }
        return Event(type: type, words: move(words), open: move(open), tail: move(tail))
    }
}

package func joined(_ words: [Word]) -> String {
    words.reduce(into: "") { text, word in
        if !text.isEmpty, word.join != true { text += " " }
        text += word.text
    }
}

/// One live session. Not thread-safe: use it from one queue.
package final class Recognizer: Recognizing {
    package static let sampleRate = 16_000.0
    static let fastCores: UInt32 = {
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0)
        return UInt32(max(cores, 1))
    }()

    package let isDetecting = false
    private let models: OpaquePointer
    private let session: OpaquePointer

    package init(modelPath: String, vadPath: String, language: String) throws {
        var error = [CChar](repeating: 0, count: 512)
        guard let models = tinyasr_load_file(modelPath, vadPath, &error, error.count) else {
            throw AppError("Cannot load the model \(modelPath): \(String(cString: error))")
        }
        tinyasr_set_threads(models, Self.fastCores)
        guard let session = tinyasr_session_new(models, language, nil, 0, 0, &error, error.count) else {
            tinyasr_free(models)
            throw AppError("Cannot start recognition: \(String(cString: error))")
        }
        self.models = models
        self.session = session
    }

    deinit {
        tinyasr_session_free(session)
        tinyasr_free(models)
    }

    package func push(_ samples: [Float]) throws -> [Event] {
        try decode(tinyasr_session_push(session, samples, samples.count))
    }

    package func finish() throws -> [Event] {
        try decode(tinyasr_session_finish(session))
    }

    private func decode(_ json: UnsafePointer<CChar>?) throws -> [Event] {
        guard let json else { return [] }
        return try JSONDecoder().decode([Event].self, from: Data(bytes: json, count: strlen(json)))
    }
}
