import AVFoundation
import CoreAudio

typealias SampleHandler = ([Float]) -> Void

/// Start and stop a capture only on this queue. It also gets the changes of the audio devices.
let captureQueue = DispatchQueue(label: "capture-control", qos: .userInitiated)

/// Problems after the start.
enum CaptureReport {
    case note(String)
    case failed(String)
}

protocol Capture: AnyObject {
    /// False after `stop`. Then a restart that waits must not start the capture again.
    var active: Bool { get }
    var report: (CaptureReport) -> Void { get set }
    func start(_ handler: @escaping SampleHandler) throws
    func stop()
}

/// Changes any PCM format to 16 kHz mono float.
final class Resampler {
    private let converter: AVAudioConverter
    private let output = AVAudioFormat(
        commonFormat: .pcmFormatFloat32, sampleRate: Recognizer.sampleRate, channels: 1, interleaved: false)!

    init(from input: AVAudioFormat) throws {
        guard input.sampleRate > 0, input.channelCount > 0, let converter = AVAudioConverter(from: input, to: output) else {
            throw AppError("Cannot convert the audio format: \(input)")
        }
        converter.downmix = true
        self.converter = converter
    }

    func convert(_ buffer: AVAudioPCMBuffer) -> [Float] {
        let ratio = output.sampleRate / buffer.format.sampleRate
        let capacity = AVAudioFrameCount(Double(buffer.frameLength) * ratio) + 64
        guard let result = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: capacity) else { return [] }
        var used = false
        converter.convert(to: result, error: nil) { _, status in
            status.pointee = used ? .noDataNow : .haveData
            defer { used = true }
            return used ? nil : buffer
        }
        return Array(UnsafeBufferPointer(start: result.floatChannelData![0], count: Int(result.frameLength)))
    }
}

package func readAudioFile(_ path: String) throws -> [Float] {
    let file = try AVAudioFile(forReading: URL(fileURLWithPath: path))
    guard let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(file.length)) else {
        throw AppError("Cannot read \(path)")
    }
    try file.read(into: buffer)
    return try Resampler(from: file.processingFormat).convert(buffer)
}

final class MicCapture: Capture {
    private(set) var active = false
    var report: (CaptureReport) -> Void = { _ in }
    private var engine = AVAudioEngine()
    private var observer: NSObjectProtocol?

    static func requestAccess() throws {
        let done = DispatchSemaphore(value: 0)
        var granted = false
        AVCaptureDevice.requestAccess(for: .audio) {
            granted = $0
            done.signal()
        }
        done.wait()
        guard granted else {
            throw AppError("No microphone permission. Open System Settings > Privacy & Security > Microphone, and allow \(permissionOwner).")
        }
    }

    func start(_ handler: @escaping SampleHandler) throws {
        try open(handler)
        active = true
    }

    func stop() {
        active = false
        close()
    }

    private func open(_ handler: @escaping SampleHandler) throws {
        close()
        engine = AVAudioEngine()
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        let resampler = try Resampler(from: format)
        input.installTap(onBus: 0, bufferSize: AVAudioFrameCount(format.sampleRate / 10), format: format) { buffer, _ in
            handler(resampler.convert(buffer))
        }
        engine.prepare()
        try engine.start()
        // The engine stops when the input device changes.
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: nil
        ) { [weak self] _ in
            captureQueue.async {
                guard let self, self.active else { return }
                self.close()
                restart(self) { try self.open(handler) }
            }
        }
    }

    private func close() {
        observer.map(NotificationCenter.default.removeObserver)
        observer = nil
        engine.inputNode.removeTap(onBus: 0)
        engine.stop()
    }
}

/// Records the sound that the Mac plays: all apps or one app. The sound stays audible.
final class SystemCapture: Capture {
    private(set) var active = false
    var report: (CaptureReport) -> Void = { _ in }
    private var tap = AudioObjectID(kAudioObjectUnknown)
    private var device = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private let queue = DispatchQueue(label: "system-audio", qos: .userInteractive)
    private var listeners: [(AudioObjectPropertySelector, AudioObjectPropertyListenerBlock)] = []
    private let app: AudioApp?
    private var processes: Set<AudioObjectID> = []

    /// `app`: capture only this app. `nil`: capture all apps.
    init(app: AudioApp?) { self.app = app }

    func start(_ handler: @escaping SampleHandler) throws {
        try open(handler)
        try listen(kAudioHardwarePropertyDefaultOutputDevice) { [weak self] in
            guard let self, self.active else { return }
            self.close()
            restart(self) { try self.open(handler) }
        }
        if app != nil {
            try listen(kAudioHardwarePropertyProcessObjectList) { [weak self] in self?.updateProcesses() }
        }
        active = true
    }

    func stop() {
        active = false
        for (selector, block) in listeners {
            var address = globalAddress(selector)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, captureQueue, block)
        }
        listeners = []
        close()
    }

    private func listen(_ selector: AudioObjectPropertySelector, _ action: @escaping () -> Void) throws {
        let block: AudioObjectPropertyListenerBlock = { _, _ in action() }
        var address = globalAddress(selector)
        try check(
            AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, captureQueue, block),
            "watch the audio system")
        listeners.append((selector, block))
    }

    /// An app can start a new helper process when it starts to play sound.
    private func updateProcesses() {
        guard let app, tap != kAudioObjectUnknown else { return }
        let current = app.audioProcesses()
        guard current != processes else { return }
        var address = globalAddress(kAudioTapPropertyDescription)
        var description: Unmanaged<CATapDescription>?
        var size = UInt32(MemoryLayout<Unmanaged<CATapDescription>?>.size)
        guard AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &description) == noErr,
            let changed = description?.takeRetainedValue()
        else { return report(.note("Cannot read the audio tap. New sound from \(app.name) can be lost.")) }
        changed.processes = Array(current)
        var reference = Unmanaged.passUnretained(changed)
        let status = withExtendedLifetime(changed) { AudioObjectSetPropertyData(tap, &address, 0, nil, size, &reference) }
        guard status == noErr else {
            return report(.note("Cannot change the audio tap (Core Audio error \(status)). New sound from \(app.name) can be lost."))
        }
        processes = current
    }

    private func open(_ handler: @escaping SampleHandler) throws {
        close()
        processes = app?.audioProcesses() ?? []
        let description = app == nil
            ? CATapDescription(monoGlobalTapButExcludeProcesses: [])
            : CATapDescription(monoMixdownOfProcesses: Array(processes))
        description.uuid = UUID()
        description.isPrivate = true
        description.muteBehavior = .unmuted
        try check(AudioHardwareCreateProcessTap(description, &tap), "create the audio tap")

        var stream = AudioStreamBasicDescription()
        var size = UInt32(MemoryLayout<AudioStreamBasicDescription>.size)
        var address = globalAddress(kAudioTapPropertyFormat)
        try check(AudioObjectGetPropertyData(tap, &address, 0, nil, &size, &stream), "read the tap format")
        guard let format = AVAudioFormat(streamDescription: &stream) else { throw AppError("The tap format is not usable.") }
        let resampler = try Resampler(from: format)

        let aggregate: [String: Any] = [
            kAudioAggregateDeviceNameKey: "LiveScribe",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceTapListKey: [
                [kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]
            ],
        ]
        try check(AudioHardwareCreateAggregateDevice(aggregate as CFDictionary, &device), "create the capture device")
        try check(
            AudioDeviceCreateIOProcIDWithBlock(&proc, device, queue) { _, input, _, _, _ in
                guard let buffer = AVAudioPCMBuffer(pcmFormat: format, bufferListNoCopy: input) else { return }
                handler(resampler.convert(buffer))
            }, "add the audio callback")
        try check(AudioDeviceStart(device, proc), "start the capture")
    }

    private func close() {
        if let proc {
            AudioDeviceStop(device, proc)
            AudioDeviceDestroyIOProcID(device, proc)
        }
        proc = nil
        if device != kAudioObjectUnknown { AudioHardwareDestroyAggregateDevice(device) }
        device = AudioObjectID(kAudioObjectUnknown)
        if tap != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tap) }
        tap = AudioObjectID(kAudioObjectUnknown)
    }

    private func check(_ status: OSStatus, _ action: String) throws {
        guard status == noErr else { throw AppError("Cannot \(action) (Core Audio error \(status)).") }
    }
}

/// A new device is sometimes not ready at once, so try three times.
private func restart(_ capture: Capture, attempt: Int = 1, _ body: @escaping () throws -> Void) {
    captureQueue.asyncAfter(deadline: .now() + 0.5) {
        guard capture.active else { return }
        do {
            try body()
            capture.report(.note("The audio device changed. Capture started again."))
        } catch {
            guard attempt < 3 else {
                return capture.report(.failed("The audio device changed. Capture cannot start again: \(error)"))
            }
            restart(capture, attempt: attempt + 1, body)
        }
    }
}
