import Testing

@testable import LiveScribeCore

private let english = Language(code: "en", name: "English", model: "en")
private let thai = Language(code: "th", name: "Thai", model: "th")
private let vietnamese = Language(code: "vi", name: "Vietnamese", model: "vi")

/// Each sample that is not 0 is speech. The guess is always Vietnamese.
private struct FakeDetector: LanguageDetecting {
    var probability: Float

    func speechSeconds(_ samples: [Float]) -> Double {
        Double(samples.filter { $0 != 0 }.count) / Recognizer.sampleRate
    }

    func guess(_ samples: [Float], among codes: [String]) -> (code: String, probability: Float)? { ("vi", probability) }
}

/// Gives one word at the first sample with speech.
private final class FakeRecognizer: Recognizing {
    let isDetecting = false
    var samples: [Float] = []

    func push(_ new: [Float]) -> [Event] {
        samples += new
        return []
    }

    func finish() -> [Event] {
        let start = Double(samples.firstIndex { $0 != 0 } ?? 0) / Recognizer.sampleRate
        return [Event(type: "commit", words: [Word(text: "a", start: start, end: start, join: nil)], open: nil, tail: nil)]
    }
}

private func sound(_ seconds: Double, _ value: Float) -> [Float] {
    [Float](repeating: value, count: Int(seconds * Recognizer.sampleRate))
}

private struct Case {
    var languages: [Language]
    /// `nil`: the detector is missing.
    var probability: Float?
    var speech: Double
    var expected: Language
    var hasNote: Bool
}

@Test func selectsALanguage() throws {
    let cases = [
        Case(languages: [english, vietnamese], probability: 0.9, speech: 1, expected: vietnamese, hasNote: false),
        Case(languages: [english, vietnamese], probability: 0.8, speech: 2, expected: vietnamese, hasNote: false),
        Case(languages: [english, vietnamese], probability: 0.3, speech: 5, expected: english, hasNote: true),
        Case(languages: [thai, vietnamese], probability: 0.3, speech: 5, expected: vietnamese, hasNote: true),
        Case(languages: [english, vietnamese], probability: nil, speech: 0.5, expected: english, hasNote: true),
        Case(languages: [thai], probability: 0.3, speech: 0.5, expected: thai, hasNote: false),
    ]
    for item in cases {
        var found: [(language: Language, note: String?)] = []
        let recognizer = FakeRecognizer()
        let auto = AutoRecognizer(
            languages: item.languages, detector: item.probability.map { FakeDetector(probability: $0) },
            load: { _ in recognizer }, onLanguage: { found.append(($0, $1)) })

        var pushed = 0.0
        while auto.isDetecting, pushed < 20 {
            _ = try auto.push(sound(0.5, 1))
            pushed += 0.5
        }
        #expect(pushed == item.speech, "\(item)")
        #expect(found.map(\.language) == [item.expected], "\(item)")
        #expect((found.first?.note != nil) == item.hasNote, "\(item)")
        // No sound is lost.
        #expect(recognizer.samples.count == sound(item.speech, 1).count, "\(item)")
    }
}

@Test func dropsLongSilenceAndKeepsTheTimes() throws {
    let recognizer = FakeRecognizer()
    let auto = AutoRecognizer(
        languages: [english, vietnamese], detector: FakeDetector(probability: 0.9),
        load: { _ in recognizer }, onLanguage: { _, _ in })
    for _ in 0..<40 { _ = try auto.push(sound(0.5, 0)) }
    #expect(auto.isDetecting)
    // The stop comes before there is enough speech.
    _ = try auto.push(sound(0.4, 1))
    let events = try auto.finish()
    #expect(recognizer.samples.count == sound(1.5, 0).count + sound(0.4, 1).count)
    #expect(events.first?.words?.first?.start == 20)
}
