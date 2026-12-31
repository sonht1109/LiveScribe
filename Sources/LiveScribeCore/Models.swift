import CryptoKit
import Foundation

package struct Language: Hashable, Identifiable, Sendable {
    package let code: String
    package let name: String
    package let model: String
    package var id: String { "\(model)/\(code)" }

    package init(code: String, name: String, model: String) {
        self.code = code
        self.name = name
        self.model = model
    }
}

package struct Model: Identifiable, Sendable {
    package let name: String
    package let hash: String
    package let megabytes: Int
    package let languages: [Language]
    package var id: String { name }
    package var title: String { languages.map(\.name).joined(separator: ", ") }
}

/// The reviewed models from `models.txt`.
package struct Catalog: Sendable {
    package let address: URL
    package let speechDetectorHash: String
    package let languageDetectorHash: String
    package let models: [Model]

    package init(_ text: String) throws {
        var address: URL?
        var detector: String?
        var languageDetector: String?
        var models: [Model] = []
        for line in text.split(separator: "\n") {
            let parts = line.split(separator: " ", maxSplits: 3).map(String.init)
            if parts.count == 2, parts[0] == "url" {
                address = URL(string: parts[1])
            } else if parts.count == 4, let megabytes = Int(parts[1]) {
                let (hash, file, label) = (parts[0], parts[2], parts[3])
                if file == ModelFiles.speechDetector { detector = hash }
                if file == ModelFiles.languageDetector { languageDetector = hash }
                guard file.hasSuffix(".tzf") else { continue }
                let name = String(file.dropLast(4))
                // The codes in the file name and the names in the label have the same order.
                let languages = zip(name.split(separator: "-"), label.components(separatedBy: ", ")).map {
                    Language(code: String($0), name: $1, model: name)
                }
                models.append(Model(name: name, hash: hash, megabytes: megabytes, languages: languages))
            }
        }
        guard let address, let detector, let languageDetector, !models.isEmpty else { throw AppError("The model list is damaged.") }
        self.address = address
        speechDetectorHash = detector
        languageDetectorHash = languageDetector
        self.models = models.sorted { $0.title < $1.title }
    }
}

/// The model files on this Mac.
package enum ModelFiles {
    package static let speechDetector = "silero_vad.onnx"
    package static let languageDetector = "tinylid.bin"
    package static let folder = URL.applicationSupportDirectory.appending(path: "LiveScribe/models")

    package static func path(_ model: String) -> String { folder.appending(path: "\(model).tzf").path }

    package static func installed() -> Set<String> {
        let files = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return Set(files.filter { $0.hasSuffix(".tzf") }.map { String($0.dropLast(4)) })
    }

    package static func remove(_ model: String) throws {
        try FileManager.default.removeItem(atPath: path(model))
    }

    /// Gets the speech detector too, if it is not there.
    package static func download(
        _ model: Model, from catalog: Catalog, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        try await download(speechDetector, hash: catalog.speechDetectorHash, from: catalog.address) { _ in }
        try await download("\(model.name).tzf", hash: model.hash, from: catalog.address, progress: progress)
    }

    /// Does nothing if the file is there.
    package static func downloadLanguageDetector(from catalog: Catalog) async throws {
        try await download(languageDetector, hash: catalog.languageDetectorHash, from: catalog.address) { _ in }
    }

    private static func download(
        _ file: String, hash: String, from address: URL, progress: @escaping @Sendable (Double) -> Void
    ) async throws {
        let files = FileManager.default
        let target = folder.appending(path: file)
        guard !files.fileExists(atPath: target.path) else { return }

        let (packed, response) = try await URLSession.shared.download(
            from: address.appending(path: "\(file).gz"), delegate: ProgressDelegate(progress))
        defer { try? files.removeItem(at: packed) }
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw AppError("The server did not give \(file).")
        }
        try check(packed, hash: hash)

        try files.createDirectory(at: folder, withIntermediateDirectories: true)
        let part = folder.appending(path: "\(file).\(UUID().uuidString).part")
        defer { try? files.removeItem(at: part) }
        try unpack(packed, to: part)
        try Task.checkCancellation()
        // Another download can finish the same file first.
        if !files.fileExists(atPath: target.path) { try files.moveItem(at: part, to: target) }
    }

    static func check(_ file: URL, hash: String) throws {
        let digest = SHA256.hash(data: try Data(contentsOf: file, options: .mappedIfSafe))
        guard digest.map({ String(format: "%02x", $0) }).joined() == hash else {
            throw AppError("The downloaded file has a wrong hash. The file was deleted.")
        }
    }

    static func unpack(_ packed: URL, to target: URL) throws {
        guard FileManager.default.createFile(atPath: target.path, contents: nil) else {
            throw AppError("Cannot write to \(target.deletingLastPathComponent().path)")
        }
        let output = try FileHandle(forWritingTo: target)
        defer { try? output.close() }
        let gunzip = Process()
        gunzip.executableURL = URL(filePath: "/usr/bin/gunzip")
        gunzip.standardInput = try FileHandle(forReadingFrom: packed)
        gunzip.standardOutput = output
        gunzip.standardError = FileHandle.nullDevice
        try gunzip.run()
        gunzip.waitUntilExit()
        guard gunzip.terminationStatus == 0 else { throw AppError("Cannot unpack the model. Is the disk full?") }
    }
}

private final class ProgressDelegate: NSObject, URLSessionTaskDelegate {
    private let progress: @Sendable (Double) -> Void
    private var observation: NSKeyValueObservation?

    init(_ progress: @escaping @Sendable (Double) -> Void) { self.progress = progress }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.progress.observe(\.fractionCompleted) { [progress] value, _ in progress(value.fractionCompleted) }
    }
}
