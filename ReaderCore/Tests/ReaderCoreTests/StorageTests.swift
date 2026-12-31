import Foundation
import Testing

@testable import ReaderCore

/// Two chapters; the whole book has eight words, three of them in the first sentence.
private func book(_ id: String = "one", title: String = "Title") -> Book {
    Book(
        id: id, title: title,
        chapters: [
            Chapter(title: "A", paragraphs: [Paragraph(text: "One two three. Four five.")]),
            Chapter(title: "B", paragraphs: [Paragraph(text: "Six seven eight.")]),
        ],
        toc: [])
}

private func at(_ chapter: Int, _ paragraph: Int, _ word: Int) -> Position {
    Position(chapter: chapter, paragraph: paragraph, word: word)
}

/// A folder of its own for a storage directory and the files that stand for books.
@MainActor private final class Folder {
    let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    var directory: URL { root.appending(path: "storage") }

    init() throws {
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    deinit {
        try? FileManager.default.removeItem(at: root)
    }

    func file(_ name: String) throws -> URL {
        let url = root.appending(path: name)
        try Data(name.utf8).write(to: url)
        return url
    }

    /// A storage that has read whatever is on disk now.
    func storage() -> Storage {
        Storage(directory: directory)
    }

    /// The path of a page's kept copy, whether or not it is there.
    func cacheFile(_ id: String) -> URL {
        directory.appending(path: "cache/\(id).cache")
    }

    func put(_ json: String, in name: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data(json.utf8).write(to: directory.appending(path: name))
    }

    func contents(of name: String) -> String? {
        try? String(contentsOf: directory.appending(path: name), encoding: .utf8)
    }

    /// The names of the files in the storage directory.
    var names: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []).sorted()
    }

    func setReadable(_ readable: Bool) throws {
        for name in names {
            try FileManager.default.setAttributes(
                [.posixPermissions: readable ? 0o644 : 0],
                ofItemAtPath: directory.appending(path: name).path)
        }
    }
}

private let address = URL(string: "https://example.com/story")!
private let webID = webBookID(for: address)

private func resource(mimeType: String? = "text/html", textEncodingName: String? = "utf-8")
    -> FetchedResource
{
    FetchedResource(
        data: Data([0, 1, 2, 255]), finalURL: URL(string: "https://example.com/story/full?page=1")!,
        mimeType: mimeType, textEncodingName: textEncodingName)
}

@MainActor struct StorageTests {
    @Test func aNewStorageHasTheDefaultsAndNoBooks() throws {
        let folder = try Folder()
        let settings = folder.storage().settings

        #expect(settings.font == "Georgia")
        #expect(settings.size == 23)
        #expect(settings.dark == nil)
        #expect(settings.wpm == 200)
        #expect(settings.listenSpeed == 1)
        #expect(settings.linesAbove == 1)
        #expect(settings.linesBelow == 2)
        #expect(!settings.waitAfterParagraph)
        #expect(settings.voiceOn)
        #expect(settings.voiceID == nil)
        #expect(folder.storage().recents.isEmpty)
    }

    @Test func settingsAndPlacesSurviveAReload() throws {
        let folder = try Folder()
        let storage = folder.storage()
        var settings = storage.settings
        settings.font = "Verdana"
        settings.size = 30
        settings.dark = true
        settings.wpm = 320
        settings.listenSpeed = 1.5
        settings.linesAbove = 0
        settings.linesBelow = 5
        settings.waitAfterParagraph = true
        settings.voiceOn = true
        settings.voiceID = "voice"
        storage.settings = settings
        _ = try storage.opened(book(), at: folder.file("a.epub"))
        storage.savePlace(at(1, 0, 1), bookID: "one")

        let reloaded = folder.storage()

        #expect(reloaded.settings == settings)
        #expect(reloaded.recents.map(\.id) == ["one"])
        #expect(reloaded.recents[0].title == "Title")
        #expect(reloaded.recents[0].place == at(1, 0, 1))
        #expect(try reloaded.opened(book(), at: folder.file("a.epub")) == at(1, 0, 1))
    }

    @Test func choosingNoneKeepsTheVoiceForLater() {
        var settings = Settings()

        settings.chooseVoice("voice")
        #expect(settings.voiceOn && settings.voiceID == "voice")

        settings.chooseVoice(nil)
        #expect(!settings.voiceOn && settings.voiceID == "voice")
    }

    @Test func readingAloudSavedAsOffStaysOff() throws {
        let folder = try Folder()
        try folder.put(#"{"voiceOn": false}"#, in: "settings.json")

        #expect(!folder.storage().settings.voiceOn)
    }

    @Test func aBookOpensAtItsStartTheFirstTime() throws {
        let folder = try Folder()

        let place = try folder.storage().opened(book(), at: folder.file("a.epub"))

        #expect(place == at(0, 0, 0))
    }

    @Test func theSameFileUnderANewNameKeepsItsPlace() throws {
        let folder = try Folder()
        let storage = folder.storage()
        _ = try storage.opened(book(), at: folder.file("a.epub"))
        storage.savePlace(at(0, 0, 3), bookID: "one")

        let renamed = try folder.file("b.epub")
        let place = try storage.opened(book(), at: renamed)

        #expect(place == at(0, 0, 3))
        #expect(storage.recents.count == 1)
        #expect(storage.recents[0].fileURL?.lastPathComponent == "b.epub")
    }

    @Test func theBookmarkFollowsAMovedFileAndGivesNothingForADeletedOne() throws {
        let folder = try Folder()
        let storage = folder.storage()
        let url = try folder.file("a.epub")
        _ = try storage.opened(book(), at: url)
        let moved = folder.root.appending(path: "moved.epub")

        try FileManager.default.moveItem(at: url, to: moved)
        #expect(folder.storage().recents[0].fileURL?.lastPathComponent == "moved.epub")

        try FileManager.default.removeItem(at: moved)
        #expect(folder.storage().recents[0].fileURL == nil)
    }

    @Test func recentBooksAreNewestFirst() throws {
        let folder = try Folder()
        let storage = folder.storage()
        _ = try storage.opened(book("one"), at: folder.file("a.epub"))
        _ = try storage.opened(book("two"), at: folder.file("b.epub"))
        #expect(storage.recents.map(\.id) == ["two", "one"])

        _ = try storage.opened(book("one"), at: folder.file("a.epub"))

        #expect(storage.recents.map(\.id) == ["one", "two"])
        #expect(folder.storage().recents.map(\.id) == ["one", "two"])
        #expect(storage.recents[0].lastOpened >= storage.recents[1].lastOpened)
    }

    @Test func theShareOfTheBookReadIsKeptWithThePlace() throws {
        let folder = try Folder()
        let storage = folder.storage()
        _ = try storage.opened(book(), at: folder.file("a.epub"))
        #expect(storage.recents[0].progress == 0)

        storage.savePlace(at(1, 0, 1), bookID: "one")

        #expect(folder.storage().recents[0].progress == 0.75)
    }

    @Test func aPlaceOutsideTheBookIsBroughtInside() throws {
        let folder = try Folder()
        let storage = folder.storage()
        _ = try storage.opened(book(), at: folder.file("a.epub"))
        storage.savePlace(at(9, 9, 9), bookID: "one")

        #expect(try storage.opened(book(), at: folder.file("a.epub")) == at(1, 0, 2))
    }

    @Test func removingABookForgetsItsPlaceAndLeavesTheFile() throws {
        let folder = try Folder()
        let storage = folder.storage()
        let url = try folder.file("a.epub")
        _ = try storage.opened(book(), at: url)
        storage.savePlace(at(1, 0, 0), bookID: "one")

        storage.remove(bookID: "one")

        #expect(folder.storage().recents.isEmpty)
        #expect(FileManager.default.fileExists(atPath: url.path))
        #expect(try storage.opened(book(), at: url) == at(0, 0, 0))
    }

    @Test func aPlaceForABookNotListedIsIgnored() throws {
        let folder = try Folder()
        let storage = folder.storage()

        storage.savePlace(at(1, 0, 0), bookID: "gone")

        #expect(storage.recents.isEmpty)
    }

    @Test(arguments: ["settings.json", "recents.json"])
    func aCorruptFileIsKeptAsideAndTheDefaultsUsed(name: String) throws {
        let folder = try Folder()
        try folder.put("{ not json", in: name)

        let storage = folder.storage()

        #expect(storage.settings == Settings())
        #expect(storage.recents.isEmpty)
        #expect(folder.contents(of: name + ".corrupt") == "{ not json")
    }

    @Test func aSecondCorruptFileDoesNotReplaceTheFirst() throws {
        let folder = try Folder()
        try folder.put("first", in: "settings.json")
        _ = folder.storage()
        try folder.put("second", in: "settings.json")

        _ = folder.storage()

        #expect(folder.contents(of: "settings.json.corrupt") == "first")
        #expect(folder.contents(of: "settings.json.2.corrupt") == "second")
    }

    @Test func missingAndUnknownKeysAndWrongKindsFallBackFieldByField() throws {
        let folder = try Folder()
        try folder.put(
            #"{"size": 30, "wpm": "fast", "linesBelow": null, "shiny": true}"#,
            in: "settings.json")

        let settings = folder.storage().settings

        var expected = Settings()
        expected.size = 30
        #expect(settings == expected)
        #expect(folder.contents(of: "settings.json.corrupt") == nil)
    }

    @Test func theAskSettingsAreKept() throws {
        let folder = try Folder()
        let storage = folder.storage()

        storage.settings.askScope = .sentence
        storage.settings.askAgreed = true

        let settings = folder.storage().settings
        #expect(settings.askScope == .sentence)
        #expect(settings.askAgreed)
    }

    @Test func anUnknownAskScopeIsTheParagraph() throws {
        let folder = try Folder()
        try folder.put(#"{"askScope": "page", "size": 30}"#, in: "settings.json")

        let settings = folder.storage().settings

        #expect(settings.askScope == .paragraph)
        #expect(settings.size == 30)
    }

    @Test func numbersOutsideTheRangesAreClampedWhenReadAndWhenSet() throws {
        let folder = try Folder()
        try folder.put(
            #"{"size": 3, "wpm": 9000, "listenSpeed": 0, "linesAbove": -2, "linesBelow": 40}"#,
            in: "settings.json")
        let storage = folder.storage()

        #expect(storage.settings.size == 16)
        #expect(storage.settings.wpm == 500)
        #expect(storage.settings.listenSpeed == 0.5)
        #expect(storage.settings.linesAbove == 0)
        #expect(storage.settings.linesBelow == 5)

        storage.settings.size = 99
        storage.settings.wpm = 1
        storage.settings.listenSpeed = 7

        #expect(storage.settings.size == 34)
        #expect(storage.settings.wpm == 80)
        #expect(storage.settings.listenSpeed == 2)
        #expect(folder.storage().settings == storage.settings)
    }

    @Test func aFileThatCannotBeReadForNowIsNeitherRenamedNorOverwritten() throws {
        let folder = try Folder()
        let first = folder.storage()
        first.settings.size = 30
        _ = try first.opened(book(), at: folder.file("a.epub"))
        let settings = try #require(folder.contents(of: "settings.json"))
        let recents = try #require(folder.contents(of: "recents.json"))

        try folder.setReadable(false)
        let storage = folder.storage()
        #expect(storage.settings == Settings())
        #expect(storage.recents.isEmpty)
        // The files can be read again before anything is written over them.
        try folder.setReadable(true)
        storage.settings.wpm = 300
        _ = try storage.opened(book("two"), at: folder.file("b.epub"))
        storage.savePlace(at(1, 0, 0), bookID: "two")
        storage.remove(bookID: "two")

        #expect(storage.settings.wpm == 300)
        #expect(folder.contents(of: "settings.json") == settings)
        #expect(folder.contents(of: "recents.json") == recents)
        #expect(folder.names == ["recents.json", "settings.json"])
    }

    @Test func aBadEntryIsCopiedAsideOnceHoweverOftenItIsRead() throws {
        let folder = try Folder()
        let json = #"[{"title": "no id"}, {"id": "kept"}]"#
        try folder.put(json, in: "recents.json")

        _ = folder.storage()
        _ = folder.storage()
        _ = folder.storage()

        #expect(folder.names == ["recents.json", "recents.json.corrupt"])

        // Another bad file is still worth keeping.
        let other = #"[{"title": "still no id"}]"#
        try folder.put(other, in: "recents.json")
        _ = folder.storage()
        _ = folder.storage()

        #expect(folder.contents(of: "recents.json.corrupt") == json)
        #expect(folder.contents(of: "recents.json.2.corrupt") == other)
        #expect(folder.contents(of: "recents.json.3.corrupt") == nil)
    }

    @Test(arguments: [".Trash", ".Trashes/501"])
    func aBookInTheTrashIsMissing(trash: String) throws {
        let folder = try Folder()
        let storage = folder.storage()
        let url = try folder.file("a.epub")
        _ = try storage.opened(book(), at: url)
        let bin = folder.root.appending(path: trash)
        try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)

        try FileManager.default.moveItem(at: url, to: bin.appending(path: "a.epub"))

        #expect(folder.storage().recents[0].fileURL == nil)
    }

    @Test func oneDamagedEntryDoesNotLoseTheOtherBooks() throws {
        let folder = try Folder()
        let json = #"[{"title": "no id"}, {"id": "kept", "future": 1}]"#
        try folder.put(json, in: "recents.json")

        let recents = folder.storage().recents

        #expect(recents.map(\.id) == ["kept"])
        #expect(recents[0].place == at(0, 0, 0))
        #expect(recents[0].progress == 0)
        #expect(folder.contents(of: "recents.json.corrupt") == json)
    }

    @Test func aWebPageKeepsItsAddressPlaceAndProgressAcrossAReload() throws {
        let folder = try Folder()
        let storage = folder.storage()
        _ = try storage.opened(book(webID), at: address)
        storage.savePlace(at(1, 0, 1), bookID: webID)

        let reloaded = folder.storage()
        let recent = try #require(reloaded.recents.first)

        #expect(recent.webURL == address)
        #expect(recent.isWeb)
        #expect(recent.bookmark.isEmpty)
        #expect(recent.fileURL == nil)
        #expect(recent.place == at(1, 0, 1))
        #expect(recent.progress == 0.75)
        #expect(try reloaded.opened(book(webID), at: address) == at(1, 0, 1))
    }

    @Test func aBookFromAFileIsWrittenWithoutAWebAddress() throws {
        let folder = try Folder()
        let storage = folder.storage()

        _ = try storage.opened(book(), at: folder.file("a.epub"))

        #expect(storage.recents[0].webURL == nil)
        #expect(!storage.recents[0].isWeb)
        #expect(folder.contents(of: "recents.json")?.contains("webURL") == false)
    }

    @Test func anEntrySavedBeforeWebPagesHasNoAddress() throws {
        let folder = try Folder()
        try folder.put(
            #"[{"id": "old", "title": "T", "bookmark": "", "lastOpened": 0, "progress": 0.5, "#
                + #""place": {"chapter": 1, "paragraph": 0, "word": 1}}]"#,
            in: "recents.json")

        let recent = try #require(folder.storage().recents.first)

        #expect(recent.webURL == nil)
        #expect(!recent.isWeb)
        #expect(recent.place == at(1, 0, 1))
        #expect(recent.progress == 0.5)
        #expect(folder.contents(of: "recents.json.corrupt") == nil)
    }

    @Test(arguments: [#""file:///etc/hosts""#, #""ftp://example.com/a""#, #""example.com""#, "7"])
    func anAddressThatIsNotAWebOneIsNotRead(json: String) throws {
        let folder = try Folder()
        try folder.put(#"[{"id": "kept", "webURL": \#(json)}]"#, in: "recents.json")

        let recent = try #require(folder.storage().recents.first)

        #expect(recent.id == "kept")
        #expect(recent.webURL == nil)
    }

    @Test(arguments: [("text/html", "utf-8"), (nil, nil)] as [(String?, String?)])
    func aKeptPageIsReadBackOffTheMainThread(mimeType: String?, encoding: String?) async throws {
        let folder = try Folder()
        let storage = folder.storage()
        let kept = resource(mimeType: mimeType, textEncodingName: encoding)
        let id = webID

        let read = await Task.detached {
            storage.cacheResource(kept, for: id)
            return storage.cachedResource(for: id)
        }.value
        let reloaded = folder.storage().cachedResource(for: id)

        for copy in [read, reloaded] {
            #expect(copy?.data == kept.data)
            #expect(copy?.finalURL == kept.finalURL)
            #expect(copy?.mimeType == mimeType)
            #expect(copy?.textEncodingName == encoding)
        }
        #expect(FileManager.default.fileExists(atPath: folder.cacheFile(id).path))
    }

    @Test func removingAWebPageDeletesItsKeptCopy() throws {
        let folder = try Folder()
        let storage = folder.storage()
        _ = try storage.opened(book(webID), at: address)
        storage.cacheResource(resource(), for: webID)

        storage.remove(bookID: webID)

        #expect(storage.cachedResource(for: webID) == nil)
        #expect(!FileManager.default.fileExists(atPath: folder.cacheFile(webID).path))
    }

    @Test func aKeptCopyThatIsMissingOrDamagedCountsAsNone() throws {
        let folder = try Folder()
        let storage = folder.storage()
        #expect(storage.cachedResource(for: webID) == nil)
        storage.cacheResource(resource(), for: webID)

        try Data("not a property list".utf8).write(to: folder.cacheFile(webID))

        #expect(storage.cachedResource(for: webID) == nil)
    }

    @Test(arguments: ["one", "../x", "url-", "url-../../x", "url-0g", "url-１２", "url-ab\n"])
    func anIdThatIsNotAWebPagesNeverNamesAFile(id: String) throws {
        let folder = try Folder()
        let storage = folder.storage()

        storage.cacheResource(resource(), for: id)

        #expect(storage.cachedResource(for: id) == nil)
        #expect(folder.names.isEmpty)
    }

    @Test func anIdThatIsNotAWebPagesNeverDeletesAFile() throws {
        let folder = try Folder()
        let storage = folder.storage()
        // Where "../x" would lead from the folder of kept copies.
        storage.cacheResource(resource(), for: webID)
        try folder.put("keep me", in: "x.cache")

        storage.remove(bookID: "../x")

        #expect(folder.contents(of: "x.cache") == "keep me")
    }

    @Test func aCopyThatCannotBeWrittenIsDoneWithout() throws {
        let folder = try Folder()
        // A file where the folder of copies should be.
        try folder.put("", in: "cache")
        let storage = folder.storage()

        storage.cacheResource(resource(), for: webID)

        #expect(storage.cachedResource(for: webID) == nil)
    }
}
