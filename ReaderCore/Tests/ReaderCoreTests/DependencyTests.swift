import Foundation
import SwiftSoup
import Testing
import ZIPFoundation

@testable import ReaderCore

/// The two libraries the importer will rely on resolve, link and run.
struct DependencyTests {
    @Test func unzipsAnArchiveHeldInMemory() throws {
        let contents = Data("hello".utf8)
        let written = try Archive(accessMode: .create)
        try written.addEntry(with: "a.txt", type: .file, uncompressedSize: Int64(contents.count)) { position, size in
            contents.subdata(in: Int(position)..<Int(position) + size)
        }
        let read = try Archive(data: try #require(written.data), accessMode: .read)
        var extracted = Data()
        _ = try read.extract(try #require(read["a.txt"])) { extracted.append($0) }
        #expect(extracted == contents)
    }

    @Test func parsesUnclosedHTML() throws {
        let document = try SwiftSoup.parse("<p>One<p>Two")
        #expect(try document.select("p").array().map { try $0.text() } == ["One", "Two"])
    }
}
