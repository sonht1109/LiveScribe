import Foundation

let usage = """
    Usage: livescribe [--source system|mic|FILE] [--app NAME] [--lang CODE] [--model NAME] [--models DIR]

      --source  system: the sound that the Mac plays (default)
                mic: the microphone
                FILE: an audio file, for tests
      --app     capture only this app, for example Chrome (default: all apps)
      --lang    one language code, for example en, vi, th (default: en)
      --model   a model name, if more than one model has the language
      --models  the folder with the models (default: ./models)

    To get more models, run ./setup.sh
    Press Ctrl-C to stop.
    """

setlocale(LC_CTYPE, "UTF-8")
var options = ["--source": "system", "--app": "", "--lang": "en", "--model": "", "--models": "models"]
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

/// Model names are language codes, for example "en-ru-uk". A variant such as "uz-Cyrl" uses the "uz" model.
func findModel() -> String {
    let files = (try? FileManager.default.contentsOfDirectory(atPath: folder)) ?? []
    let models = files.filter { $0.hasSuffix(".tzf") }.map { String($0.dropLast(4)) }.sorted()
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

/// The recognizer runs only on this queue. The audio callbacks must not wait for it.
let work = DispatchQueue(label: "recognizer", qos: .userInteractive)
let audioLock = NSLock()
var backlog = 0
var heardSound = false
let maxBacklog = Int(Recognizer.sampleRate) * 10

/// Samples with sound but no text. `nil` after the first text or the hint. Use it only on the `work` queue.
var soundWithoutText: Int? = 0

/// The model writes nothing when the language is wrong, so tell the user.
func hintIfNoText(_ events: [Event], _ samples: [Float]) {
    guard let count = soundWithoutText else { return }
    if events.contains(where: { !($0.words ?? []).isEmpty || !($0.open ?? []).isEmpty || !($0.tail ?? []).isEmpty }) {
        soundWithoutText = nil
    } else if samples.contains(where: { abs($0) > 0.01 }) {
        soundWithoutText = count + samples.count
        if count + samples.count > Int(Recognizer.sampleRate) * 8 {
            soundWithoutText = nil
            Terminal.note("Sound arrives, but there is no text. Is the speech in \"\(language)\"? If not, use --lang, for example --lang vi.")
        }
    }
}

do {
    let app = appName.isEmpty ? nil : try AudioApp(matching: appName)
    let model = findModel()
    let recognizer = try Recognizer(
        modelPath: "\(folder)/\(model).tzf", vadPath: "\(folder)/silero_vad.onnx", language: language)

    if source != "system", source != "mic" {
        let samples = try readAudioFile(source)
        let chunk = Int(Recognizer.sampleRate / 10)
        for start in stride(from: 0, to: samples.count, by: chunk) {
            Terminal.show(try recognizer.push(Array(samples[start..<min(start + chunk, samples.count)])))
        }
        Terminal.show(try recognizer.finish())
        exit(0)
    }

    if source == "mic" { try MicCapture.requestAccess() }
    let capture: Capture = source == "mic" ? MicCapture() : SystemCapture(app: app)

    try capture.start { samples in
        let accepted = audioLock.withLock {
            if samples.contains(where: { $0 != 0 }) { heardSound = true }
            // Without a limit, a slow Mac gets more and more delay and uses more and more memory.
            guard backlog + samples.count <= maxBacklog else { return false }
            backlog += samples.count
            return true
        }
        guard accepted else { return Terminal.note("The Mac is too slow. Some audio is lost.") }
        work.async {
            defer { audioLock.withLock { backlog -= samples.count } }
            do {
                let events = try recognizer.push(samples)
                Terminal.show(events)
                hintIfNoText(events, samples)
            } catch { fail("Cannot read the result: \(error)") }
        }
    }
    let place = source == "mic" ? "the microphone" : app?.name ?? "all apps"
    Terminal.note("Listening to \(place) (language \(language), model \(model)). Press Ctrl-C to stop.")

    // macOS gives silence, not an error, when the permission is missing.
    DispatchQueue.main.asyncAfter(deadline: .now() + 8) {
        guard !audioLock.withLock({ heardSound }) else { return }
        let page = source == "mic" ? "Microphone" : "Screen & System Audio Recording"
        Terminal.note("No sound yet. If sound plays now, open System Settings > Privacy & Security > \(page), and allow your terminal app.")
    }

    let signals = [SIGINT, SIGTERM].map { number in
        signal(number, SIG_IGN)
        let handler = DispatchSource.makeSignalSource(signal: number, queue: .main)
        handler.setEventHandler {
            capture.stop()
            work.sync {
                do { Terminal.show(try recognizer.finish()) } catch { fail("Cannot read the result: \(error)") }
            }
            exit(0)
        }
        handler.resume()
        return handler
    }
    withExtendedLifetime(signals) { RunLoop.main.run() }
} catch {
    fail("\(error)")
}
