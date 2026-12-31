import Foundation

/// The program that macOS shows in the privacy settings.
let permissionOwner = Bundle.main.bundlePath.hasSuffix(".app") ? "LiveScribe" : "your terminal app"

/// Connects one capture to one recognizer. For a new source or language, make a new object.
package final class Transcriber {
    package enum Source: Hashable, Sendable {
        case microphone
        /// `nil`: all apps.
        case system(AudioApp?)
    }

    package enum Note: Equatable {
        case noSound(Source)
        /// The model writes nothing when the language is wrong.
        case noText
        case other(String)

        package var text: String {
            switch self {
            case .noSound(let source):
                let page = source == .microphone ? "Microphone" : "Screen & System Audio Recording"
                return "No sound yet. If sound plays now, open System Settings > Privacy & Security > \(page), and allow \(permissionOwner)."
            case .noText: return "Sound arrives, but there is no text. Is the language correct?"
            case .other(let text): return text
            }
        }
    }

    package enum Update {
        case events([Event])
        /// The loudest sample of the last 0.1 s, from 0 to 1.
        case level(Float)
        case note(Note)
        /// The capture does not work anymore. Call `stop`.
        case failed(String)
    }

    private let recognizer: any Recognizing
    private let source: Source
    private let capture: Capture
    private let onUpdate: (Update) -> Void

    /// The recognizer runs only on this queue. The audio callbacks must not wait for it.
    private let work = DispatchQueue(label: "recognizer", qos: .userInteractive)
    private let lock = NSLock()
    private var backlog = 0
    private var heardSound = false
    private var stopped = false
    private let maxBacklog = Int(Recognizer.sampleRate) * 10

    // Only for the `work` queue.
    /// Samples with sound but no text. `nil` after the first text or the hint.
    private var soundWithoutText: Int? = 0
    private var peak: Float = 0
    private var peakSamples = 0

    /// `onUpdate` runs on background queues. It must not call `stop` directly.
    package init(_ recognizer: any Recognizing, source: Source, onUpdate: @escaping (Update) -> Void) {
        self.recognizer = recognizer
        self.source = source
        self.onUpdate = onUpdate
        switch source {
        case .microphone: capture = MicCapture()
        case .system(let app): capture = SystemCapture(app: app)
        }
        capture.report = { report in
            switch report {
            case .note(let text): onUpdate(.note(.other(text)))
            case .failed(let text): onUpdate(.failed(text))
            }
        }
    }

    /// Can wait for the user to answer the microphone question.
    package func start() throws {
        if source == .microphone { try MicCapture.requestAccess() }
        try captureQueue.sync {
            do {
                try capture.start { [weak self] in self?.receive($0) }
            } catch {
                capture.stop()
                throw error
            }
        }
        // macOS gives silence, not an error, when the permission is missing.
        captureQueue.asyncAfter(deadline: .now() + 8) { [weak self] in
            guard let self, self.lock.withLock({ !self.heardSound && !self.stopped }) else { return }
            self.onUpdate(.note(.noSound(self.source)))
        }
    }

    /// Returns after the last text is sent.
    package func stop() {
        guard lock.withLock({ defer { stopped = true }; return !stopped }) else { return }
        captureQueue.sync { capture.stop() }
        _ = work.sync { run { try recognizer.finish() } }
    }

    private func receive(_ samples: [Float]) {
        let accepted = lock.withLock {
            if samples.contains(where: { $0 != 0 }) { heardSound = true }
            // Without a limit, a slow Mac gets more and more delay and uses more and more memory.
            guard backlog + samples.count <= maxBacklog else { return false }
            backlog += samples.count
            return true
        }
        guard accepted else { return onUpdate(.note(.other("The Mac is too slow. Some audio is lost."))) }
        work.async { [self] in
            defer { lock.withLock { backlog -= samples.count } }
            sendLevel(samples)
            let events = run { try recognizer.push(samples) }
            hintIfNoText(events, samples)
        }
    }

    private func run(_ body: () throws -> [Event]) -> [Event] {
        do {
            let events = try body()
            if !events.isEmpty { onUpdate(.events(events)) }
            return events
        } catch let error as AppError {
            onUpdate(.failed(error.description))
            return []
        } catch {
            onUpdate(.failed("Cannot read the result: \(error)"))
            return []
        }
    }

    private func sendLevel(_ samples: [Float]) {
        peak = samples.reduce(peak) { max($0, abs($1)) }
        peakSamples += samples.count
        guard peakSamples >= Int(Recognizer.sampleRate / 10) else { return }
        onUpdate(.level(min(peak, 1)))
        (peak, peakSamples) = (0, 0)
    }

    private func hintIfNoText(_ events: [Event], _ samples: [Float]) {
        guard !recognizer.isDetecting, let count = soundWithoutText else { return }
        if events.contains(where: { !($0.words ?? []).isEmpty || !($0.open ?? []).isEmpty || !($0.tail ?? []).isEmpty }) {
            soundWithoutText = nil
        } else if samples.contains(where: { abs($0) > 0.01 }) {
            soundWithoutText = count + samples.count
            if count + samples.count > Int(Recognizer.sampleRate) * 8 {
                soundWithoutText = nil
                onUpdate(.note(.noText))
            }
        }
    }
}
