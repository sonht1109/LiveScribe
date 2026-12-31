import Foundation

/// The text file of one session. Each line goes to the disk immediately, so a crash does not lose it.
package final class SessionFile: @unchecked Sendable {
    package let url: URL
    private let onFailure: @Sendable (Error) -> Void

    /// A slow disk must not stop the app.
    private let queue = DispatchQueue(label: "session file")

    // Only for the `queue`.
    private var unsaved = ""
    private var failed = false

    /// The first line makes the file, so a session without text has no file.
    /// `onFailure` runs on a background queue, one time until a line is saved again.
    package init(folder: URL, start: Date, onFailure: @escaping @Sendable (Error) -> Void) {
        url = folder.appending(path: Self.name(start))
        self.onFailure = onFailure
    }

    /// The order of the names is the order of the times.
    package static func name(_ start: Date) -> String {
        let format = DateFormatter()
        format.locale = Locale(identifier: "en_US_POSIX")
        format.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "Transcript \(format.string(from: start)).txt"
    }

    /// Makes the folder, and fails if the app cannot write into it.
    package static func prepare(_ folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard FileManager.default.isWritableFile(atPath: folder.path) else {
            throw CocoaError(.fileWriteNoPermission, userInfo: [NSFilePathErrorKey: folder.path])
        }
    }

    /// After a failure, the next line tries again with all lines that are not saved.
    package func add(_ line: String) {
        queue.async { [self] in
            unsaved += line + "\n"
            save()
        }
    }

    /// Waits for the last lines, but not without a limit, so that the app can always close.
    package func finish() {
        let last = DispatchWorkItem { [self] in if !unsaved.isEmpty { save() } }
        queue.async(execute: last)
        _ = last.wait(timeout: .now() + 2)
    }

    private func save() {
        do {
            try append(Data(unsaved.utf8))
            unsaved = ""
            failed = false
        } catch {
            if !failed { onFailure(error) }
            failed = true
        }
    }

    private func append(_ data: Data) throws {
        try Self.prepare(url.deletingLastPathComponent())
        if !FileManager.default.fileExists(atPath: url.path) { try Data().write(to: url, options: .withoutOverwriting) }
        let file = try FileHandle(forWritingTo: url)
        defer { try? file.close() }
        let end = try file.seekToEnd()
        do {
            try file.write(contentsOf: data)
        } catch {
            // Without this, the next try can write a part two times.
            try? file.truncate(atOffset: end)
            throw error
        }
    }
}
