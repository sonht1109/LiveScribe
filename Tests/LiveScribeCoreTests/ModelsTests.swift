import Foundation
import Testing

@testable import LiveScribeCore

private let list = URL(filePath: #filePath).deletingLastPathComponent().appending(path: "../../models.txt")

@Test func readsTheRealModelList() throws {
    let catalog = try Catalog(String(contentsOf: list, encoding: .utf8))
    #expect(catalog.models.count == 38)
    #expect(catalog.address.scheme == "https")
    #expect(catalog.languageDetectorHash.count == 64)
    for model in catalog.models {
        // Each language code must have a name.
        #expect(model.languages.count == model.name.split(separator: "-").count)
        #expect(model.hash.count == 64)
    }
    let ukrainian = catalog.models.flatMap(\.languages).filter { $0.name == "Ukrainian" }
    #expect(ukrainian == [Language(code: "uk", name: "Ukrainian", model: "en-ru-uk")])
}

@Test func refusesADamagedList() {
    #expect(throws: AppError.self) { try Catalog("") }
}

@Test func checksAndUnpacksADownload() throws {
    let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    // "hi" in gzip format.
    let packed = folder.appending(path: "a.gz")
    try #require(Data(base64Encoded: "H4sIAAAAAAAC/8vIBACsKpPYAgAAAA==")).write(to: packed)
    #expect(throws: AppError.self) { try ModelFiles.check(packed, hash: String(repeating: "0", count: 64)) }

    let target = folder.appending(path: "a")
    try ModelFiles.unpack(packed, to: target)
    #expect(try String(contentsOf: target, encoding: .utf8) == "hi")
    #expect(throws: AppError.self) { try ModelFiles.unpack(target, to: folder.appending(path: "b")) }
}
