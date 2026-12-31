import CTinyASR
import Foundation

package protocol Recognizing: AnyObject {
    /// True while the language is not known. Then there is no text yet.
    var isDetecting: Bool { get }
    func push(_ samples: [Float]) throws -> [Event]
    func finish() throws -> [Event]
}

protocol LanguageDetecting {
    /// How many seconds of speech the samples have.
    func speechSeconds(_ samples: [Float]) -> Double
    /// The most probable of the codes. `nil`: no speech, or no known code.
    func guess(_ samples: [Float], among codes: [String]) -> (code: String, probability: Float)?
}

/// Keeps the first sound, finds its language, and then gives all the sound to the recognizer for this language.
/// It selects the language one time. Not thread-safe: use it from one queue.
package final class AutoRecognizer: Recognizing {
    /// Short speech needs a higher probability. These values come from the tinyasr demo.
    private static let steps: [(speech: Double, probability: Float)] = [(1, 0.85), (2, 0.75), (5, 0.6)]
    /// Do not wait longer than this for more speech.
    private static let longestWait = 10.0
    /// Speech can start in the last part of the silence, so keep this part.
    private static let keptSilence = 1.5

    private let languages: [Language]
    private let detector: LanguageDetecting?
    private let load: (Language) throws -> any Recognizing
    private let onLanguage: (Language, _ note: String?) -> Void

    private var recognizer: (any Recognizing)?
    private var waiting: [Float] = []
    private var unchecked = 0
    private var step = 0
    private var droppedSeconds = 0.0

    package var isDetecting: Bool { recognizer == nil }

    /// `languages` must not be empty. `onLanguage` runs on the queue that calls `push` or `finish`.
    package convenience init(
        languages: [Language], folder: URL, onLanguage: @escaping (Language, _ note: String?) -> Void
    ) {
        let vad = folder.appending(path: ModelFiles.speechDetector)
        self.init(
            languages: languages,
            detector: LanguageDetector(model: folder.appending(path: ModelFiles.languageDetector), vad: vad),
            load: { language in
                try Recognizer(
                    modelPath: folder.appending(path: "\(language.model).tzf").path, vadPath: vad.path, language: language.code)
            },
            onLanguage: onLanguage)
    }

    init(
        languages: [Language], detector: LanguageDetecting?, load: @escaping (Language) throws -> any Recognizing,
        onLanguage: @escaping (Language, _ note: String?) -> Void
    ) {
        self.languages = languages
        self.detector = detector
        self.load = load
        self.onLanguage = onLanguage
    }

    package func push(_ samples: [Float]) throws -> [Event] {
        if let recognizer { return shifted(try recognizer.push(samples)) }
        waiting += samples
        unchecked += samples.count
        guard unchecked >= Int(Recognizer.sampleRate / 2) else { return [] }
        unchecked = 0
        return try detect(atEnd: false)
    }

    package func finish() throws -> [Event] {
        var events: [Event] = []
        if recognizer == nil, !waiting.isEmpty { events = try detect(atEnd: true) }
        if let recognizer { events += shifted(try recognizer.finish()) }
        return events
    }

    private func detect(atEnd: Bool) throws -> [Event] {
        guard languages.count > 1 else { return try start(languages[0], note: nil) }
        guard let detector else {
            let language = fallback(nil)
            return try start(language, note: "Cannot load the language detector. The language is now \(language.name).")
        }

        let speech = detector.speechSeconds(waiting)
        guard speech > 0 else {
            let extra = waiting.count - Int(Recognizer.sampleRate * Self.keptSilence)
            if extra > 0 {
                waiting.removeFirst(extra)
                droppedSeconds += Double(extra) / Recognizer.sampleRate
            }
            return []
        }

        let reached = Self.steps.lastIndex { speech >= $0.speech }
        let last = atEnd || reached == Self.steps.count - 1
            || Double(waiting.count) >= Self.longestWait * Recognizer.sampleRate
        guard last || (reached.map { $0 >= step } ?? false) else { return [] }
        step = (reached ?? 0) + 1

        let guess = detector.guess(waiting, among: languages.map(\.code))
        let guessed = guess.flatMap { guess in languages.first { $0.code == guess.code } }
        if let guess, let guessed, guess.probability >= Self.steps[reached ?? 0].probability {
            return try start(guessed, note: nil)
        }
        guard last else { return [] }
        let language = fallback(guessed)
        return try start(language, note: "The language is not clear. The language is now \(language.name).")
    }

    private func fallback(_ guessed: Language?) -> Language {
        languages.first { $0.code == "en" } ?? guessed ?? languages[0]
    }

    private func start(_ language: Language, note: String?) throws -> [Event] {
        let samples = waiting
        waiting = []
        let recognizer = try load(language)
        self.recognizer = recognizer
        onLanguage(language, note)
        return shifted(try recognizer.push(samples))
    }

    /// The recognizer does not know about the dropped silence.
    private func shifted(_ events: [Event]) -> [Event] {
        droppedSeconds == 0 ? events : events.map { $0.shifted(by: droppedSeconds) }
    }
}

private final class LanguageDetector: LanguageDetecting {
    private let model: OpaquePointer

    init?(model file: URL, vad: URL) {
        guard let data = try? Data(contentsOf: file), let vadData = try? Data(contentsOf: vad),
            let model = data.withUnsafeBytes({ tinylid_load($0.bindMemory(to: UInt8.self).baseAddress, $0.count) })
        else { return nil }
        guard vadData.withUnsafeBytes({ tinylid_set_vad(model, $0.bindMemory(to: UInt8.self).baseAddress, $0.count) }) == 0 else {
            tinylid_free(model)
            return nil
        }
        tinylid_set_threads(model, Recognizer.fastCores)
        self.model = model
    }

    deinit { tinylid_free(model) }

    func speechSeconds(_ samples: [Float]) -> Double {
        var speech = [Float](repeating: 0, count: samples.count)
        return Double(max(tinylid_speech(model, samples, samples.count, &speech), 0)) / Recognizer.sampleRate
    }

    func guess(_ samples: [Float], among codes: [String]) -> (code: String, probability: Float)? {
        var code = [CChar](repeating: 0, count: 32)
        var probability: Float = 0
        let found = tinylid_detect(
            model, samples, samples.count, codes.joined(separator: ","), &code, code.count, &probability)
        return found == 1 ? (String(cString: code), probability) : nil
    }
}
