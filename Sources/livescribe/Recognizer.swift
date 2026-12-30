import CTinyASR
import Foundation

struct AppError: Error, CustomStringConvertible {
    let description: String
    init(_ text: String) { description = text }
}

struct Word: Decodable {
    let text: String
    let start: Double
    let end: Double
    let join: Bool?
}

struct Event: Decodable {
    let type: String
    let words: [Word]?
    let open: [Word]?
    let tail: [Word]?
}

func joined(_ words: [Word]) -> String {
    words.reduce(into: "") { text, word in
        if !text.isEmpty, word.join != true { text += " " }
        text += word.text
    }
}

/// One live session. Not thread-safe: use it from one queue.
final class Recognizer {
    static let sampleRate = 16_000.0
    private let models: OpaquePointer
    private let session: OpaquePointer

    init(modelPath: String, vadPath: String, language: String) throws {
        var error = [CChar](repeating: 0, count: 512)
        guard let models = tinyasr_load_file(modelPath, vadPath, &error, error.count) else {
            throw AppError("Cannot load the model \(modelPath): \(String(cString: error))")
        }
        var cores: Int32 = 0
        var size = MemoryLayout<Int32>.size
        sysctlbyname("hw.perflevel0.physicalcpu", &cores, &size, nil, 0)
        tinyasr_set_threads(models, UInt32(max(cores, 1)))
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

    func push(_ samples: [Float]) throws -> [Event] {
        try decode(tinyasr_session_push(session, samples, samples.count))
    }

    func finish() throws -> [Event] {
        try decode(tinyasr_session_finish(session))
    }

    private func decode(_ json: UnsafePointer<CChar>?) throws -> [Event] {
        guard let json else { return [] }
        return try JSONDecoder().decode([Event].self, from: Data(bytes: json, count: strlen(json)))
    }
}
