import Foundation
import LiveScribeCore

let usage = """
    Usage: livescribe [--source system|mic|FILE] [--app NAME] [--lang CODE] [--model NAME] [--models DIR]

      --source  system: the sound that the Mac plays (default)
                mic: the microphone
                FILE: an audio file, for tests
      --app     capture only this app, for example Chrome (default: all apps)
      --lang    one language code, for example en, vi, th (default: en)
                auto: finds the language from the first seconds of speech
      --model   a model name, if more than one model has the language
      --models  the folder with the models (default: the models of the LiveScribe app)

    To get more models, run ./setup.sh
    Press Ctrl-C to stop.
    """

setlocale(LC_CTYPE, "UTF-8")
var options = ["--source": "system", "--app": "", "--lang": "en", "--model": "", "--models": ModelFiles.folder.path]
var arguments = Array(CommandLine.arguments.dropFirst())
while let name = arguments.first {
    if name == "--help" || name == "-h" {
        print(usage)
        exit(0)
    }
    guard options[name] != nil, arguments.count > 1 else { fail("Bad option: \(name)\n\n\(usage)") }
    options[name] = arguments[1]
    arguments.removeFirst(2)
}
let source = options["--source"]!, language = options["--lang"]!, folder = options["--models"]!
let appName = options["--app"]!
if !appName.isEmpty, source != "system" { fail("Use --app only with --source system.") }

func modelNames() -> [String] {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    return files.filter { $0.hasSuffix(".tzf") }.map { String($0.dropLast(4)) }.sorted()
}

func makeAutoRecognizer() -> AutoRecognizer {
    let wanted = options["--model"]!
    let languages = modelNames().filter { wanted.isEmpty || $0 == wanted }.flatMap { model in
        model.split(separator: "-").map { Language(code: String($0), name: String($0), model: model) }
    }
    if languages.isEmpty { fail("No model \(wanted) in \(folder). To get one, run ./setup.sh") }
    return AutoRecognizer(languages: languages, folder: URL(filePath: folder)) { found, note in
        Terminal.note(note ?? "The language is \(found.code) (model \(found.model)).")
    }
}

/// Model names are language codes, for example "en-ru-uk". A variant such as "uz-Cyrl" uses the "uz" model.
func findModel() -> String {
    let models = modelNames()
    let wanted = options["--model"]!
    let base = language.lowercased().split(separator: "-").first ?? ""
    let found = wanted.isEmpty ? models.filter { $0.split(separator: "-").contains(base) } : models.filter { $0 == wanted }
    guard let model = found.first else {
        fail("No model for \"\(wanted.isEmpty ? language : wanted)\" in \(folder). Models here: "
            + "\(models.isEmpty ? "none" : models.joined(separator: ", ")). To get one, run ./setup.sh")
    }
    if found.count > 1 { Terminal.note("Models with \(language): \(found.joined(separator: ", ")). To select one, use --model.") }
    return model
}

func show(_ update: Transcriber.Update) {
    switch update {
    case .events(let events): Terminal.show(events)
    case .level: break
    case .note(.noText):
        Terminal.note("Sound arrives, but there is no text. Is the speech in \"\(language)\"? If not, use --lang, for example --lang vi.")
    case .note(let note): Terminal.note(note.text)
    case .failed(let text): fail(text)
    }
}

do {
    let app = appName.isEmpty ? nil : try AudioApp(matching: appName)
    let recognizer: any Recognizing
    let description: String
    if language == "auto" {
        recognizer = makeAutoRecognizer()
        description = "automatic language"
    } else {
        let model = findModel()
        recognizer = try Recognizer(
            modelPath: "\(folder)/\(model).tzf", vadPath: "\(folder)/\(ModelFiles.speechDetector)", language: language)
        description = "language \(language), model \(model)"
    }

    if source != "system", source != "mic" {
        let samples = try readAudioFile(source)
        let chunk = Int(Recognizer.sampleRate / 10)
        for start in stride(from: 0, to: samples.count, by: chunk) {
            Terminal.show(try recognizer.push(Array(samples[start..<min(start + chunk, samples.count)])))
        }
        Terminal.show(try recognizer.finish())
        exit(0)
    }

    let transcriber = Transcriber(recognizer, source: source == "mic" ? .microphone : .system(app), onUpdate: show)
    try transcriber.start()
    let place = source == "mic" ? "the microphone" : app?.name ?? "all apps"
    Terminal.note("Listening to \(place) (\(description)). Press Ctrl-C to stop.")

    let signals = [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let handler = DispatchSource.makeSignalSource(signal: number, queue: .main)
        handler.setEventHandler {
            transcriber.stop()
            exit(0)
        }
        handler.resume()
        return handler
    }
    withExtendedLifetime(signals) { RunLoop.main.run() }
} catch {
    fail("\(error)")
}
