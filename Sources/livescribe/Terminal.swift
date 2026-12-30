import Foundation
import LiveScribeCore

/// Final text goes to stdout. Live text and notes go to stderr, so a pipe gets only final text.
enum Terminal {
    private static let live = isatty(STDERR_FILENO) == 1
    private static let lock = NSLock()

    static func note(_ text: String) {
        lock.withLock { writeError((live ? "\r\u{1B}[K" : "") + text + "\n") }
    }

    static func show(_ events: [Event]) {
        lock.withLock {
            for event in events {
                if event.type == "commit", let words = event.words, let first = words.first {
                    if live { writeError("\r\u{1B}[K") }
                    let time = Int(first.start)
                    let stamp = String(format: "[%02d:%02d:%02d] ", time / 3600, time / 60 % 60, time % 60)
                    FileHandle.standardOutput.write(Data((stamp + joined(words) + "\n").utf8))
                } else if event.type == "partial", live {
                    let text = joined((event.open ?? []) + (event.tail ?? []))
                    writeError("\r\u{1B}[K\u{1B}[2m\(lastColumns(of: text, width: width() - 1))\u{1B}[0m")
                }
            }
        }
    }

    /// Keeps the live text on one line. Shows its newest part.
    private static func lastColumns(of text: String, width: Int) -> String {
        var used = 0
        var start = text.endIndex
        for index in text.indices.reversed() {
            used += text[index].unicodeScalars.reduce(0) { $0 + max(Int(wcwidth(wchar_t($1.value))), 0) }
            if used > width { break }
            start = index
        }
        return String(text[start...])
    }

    private static func width() -> Int {
        var size = winsize()
        return ioctl(STDERR_FILENO, TIOCGWINSZ, &size) == 0 && size.ws_col > 1 ? Int(size.ws_col) : 80
    }

    private static func writeError(_ text: String) {
        FileHandle.standardError.write(Data(text.utf8))
    }
}

func fail(_ text: String) -> Never {
    Terminal.note(text)
    exit(1)
}
