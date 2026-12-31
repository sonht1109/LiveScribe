import Foundation
import Testing

@testable import LiveScribeCore

private final class Failures: @unchecked Sendable {
    private let lock = NSLock()
    private var number = 0
    var count: Int { lock.withLock { number } }
    func add() { lock.withLock { number += 1 } }
}

@Test func namesOfSessionFilesSortByTime() {
    let start = Date(timeIntervalSince1970: 1_700_000_000)
    // One second, one hour, one day, one month, and one year later.
    let names = [0, 1, 3600, 86_400, 2_678_400, 31_622_400].map { SessionFile.name(start + $0) }
    #expect(names == names.sorted())
    #expect(Set(names).count == names.count)
}

@Test func savesEachLineAndContinuesAnOldFile() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    let failures = Failures()
    let start = Date.now
    let first = SessionFile(folder: folder, start: start, onFailure: { _ in failures.add() })
    first.finish()
    #expect(!FileManager.default.fileExists(atPath: first.url.path))

    first.add("one")
    first.add("hai ngày")
    first.finish()
    #expect(try String(contentsOf: first.url, encoding: .utf8) == "one\nhai ngày\n")

    let second = SessionFile(folder: folder, start: start, onFailure: { _ in failures.add() })
    second.add("three")
    second.finish()
    #expect(try String(contentsOf: second.url, encoding: .utf8) == "one\nhai ngày\nthree\n")
    #expect(failures.count == 0)
}

@Test func triesAgainAfterAFailure() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    defer { try? FileManager.default.removeItem(at: folder) }
    // A file with the name of the folder makes each write fail.
    try Data().write(to: folder)
    let failures = Failures()
    let file = SessionFile(folder: folder, start: .now, onFailure: { _ in failures.add() })
    file.add("one")
    file.add("two")
    file.finish()
    #expect(failures.count == 1)

    try FileManager.default.removeItem(at: folder)
    file.add("three")
    file.finish()
    #expect(try String(contentsOf: file.url, encoding: .utf8) == "one\ntwo\nthree\n")
}
