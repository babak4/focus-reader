// What is kept between runs: settings and recent books as JSON files, and copies of web pages.
import Foundation
import Observation

private let settingsFile = "settings.json"
private let recentsFile = "recents.json"
private let cacheFolder = "cache"
private let bookStart = Position(chapter: 0, paragraph: 0, word: 0)

/// Whether an address is one that is downloaded from.
public func isWebAddress(_ url: URL) -> Bool {
    ["http", "https"].contains(url.scheme?.lowercased())
}

/// The reader's choices. The defaults are those of a first launch.
public struct Settings: Codable, Equatable, Sendable {
    public static let sizes = 16.0...34.0
    public static let speeds = 80...500
    public static let listenSpeeds = 0.5...2.0
    public static let lineCounts = 0...5

    public var font = "Georgia"
    public var size = 23.0
    /// Nil until chosen: the theme follows the system.
    public var dark: Bool?
    /// Words a minute when reading silently.
    public var wpm = 200
    /// A multiple of the voice's own pace.
    public var listenSpeed = 1.0
    public var linesAbove = 1
    public var linesBelow = 2
    public var waitAfterParagraph = false
    public var voiceOn = true
    public var voiceID: String?
    /// The passage sent with a question unless another is picked.
    public var askScope = AskScope.paragraph
    /// Whether the reader has agreed to text being sent to Claude.
    public var askAgreed = false

    public init() {}

    /// Nil is None: reading aloud goes off, and the voice is kept for when it comes back on.
    public mutating func chooseVoice(_ id: String?) {
        voiceOn = id != nil
        if let id { voiceID = id }
    }

    /// Each field that is missing or unreadable keeps its default, so that a file written by
    /// another version still counts.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        values.read(.font, into: &font)
        values.read(.size, into: &size)
        values.read(.dark, into: &dark)
        values.read(.wpm, into: &wpm)
        values.read(.listenSpeed, into: &listenSpeed)
        values.read(.linesAbove, into: &linesAbove)
        values.read(.linesBelow, into: &linesBelow)
        values.read(.waitAfterParagraph, into: &waitAfterParagraph)
        values.read(.voiceOn, into: &voiceOn)
        values.read(.voiceID, into: &voiceID)
        values.read(.askScope, into: &askScope)
        values.read(.askAgreed, into: &askAgreed)
    }

    /// With every number brought within its range.
    var clamped: Settings {
        var settings = self
        settings.size = size.clamped(to: Self.sizes)
        settings.wpm = wpm.clamped(to: Self.speeds)
        settings.listenSpeed = listenSpeed.clamped(to: Self.listenSpeeds)
        settings.linesAbove = linesAbove.clamped(to: Self.lineCounts)
        settings.linesBelow = linesBelow.clamped(to: Self.lineCounts)
        return settings
    }
}

/// A book that has been opened, and where its reader stopped.
public struct RecentBook: Codable, Identifiable, Sendable {
    public let id, title: String
    /// Empty for a web page.
    public var bookmark: Data
    /// The address of a web page, nil for a file.
    public var webURL: URL?
    public var place: Position
    public var lastOpened: Date
    /// The share of the book's words before `place`.
    public var progress: Double

    init(
        id: String, title: String, bookmark: Data, place: Position, lastOpened: Date,
        progress: Double, webURL: URL? = nil
    ) {
        self.id = id
        self.title = title
        self.bookmark = bookmark
        self.place = place
        self.lastOpened = lastOpened
        self.progress = progress
        self.webURL = webURL
    }

    /// Only the id is needed; any other field that is missing or unreadable takes a default.
    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        var title = ""
        values.read(.title, into: &title)
        self.title = title
        bookmark = Data()
        place = bookStart
        lastOpened = .distantPast
        progress = 0
        values.read(.bookmark, into: &bookmark)
        values.read(.place, into: &place)
        values.read(.lastOpened, into: &lastOpened)
        values.read(.progress, into: &progress)
        values.read(.webURL, into: &webURL)
        // It will be downloaded from, so nothing else is taken from the file.
        if let url = webURL, !isWebAddress(url) { webURL = nil }
    }

    public var isWeb: Bool { webURL != nil }

    /// Where the file is now, even if moved or renamed. Nil if it cannot be found, or has been
    /// thrown away, and for a web page.
    public var fileURL: URL? {
        var isStale = false
        guard !bookmark.isEmpty,
            let url = try? URL(
                resolvingBookmarkData: bookmark, options: [.withoutUI, .withoutMounting],
                bookmarkDataIsStale: &isStale),
            FileManager.default.fileExists(atPath: url.path),
            // The bookmark follows a file into the Trash, which each disk names for itself.
            !url.pathComponents.contains(where: [".Trash", ".Trashes"].contains)
        else { return nil }
        return url
    }
}

/// Reads the files once, then writes each change at once.
@MainActor @Observable public final class Storage {
    public var settings: Settings {
        get { stored }
        set {
            let settings = newValue.clamped
            guard settings != stored else { return }
            stored = settings
            write(settings, to: settingsFile)
        }
    }

    /// The most recently opened first.
    public private(set) var recents: [RecentBook]

    private var stored: Settings
    /// Never changes, so the kept copies can be reached from any thread.
    private let directory: URL
    /// The files that are there but could not be read, which are not to be written over.
    private let unreadable: Set<String>
    /// The book last opened, to work out how far through it a place is.
    @ObservationIgnored private var reading: (id: String, navigator: Navigator)?

    public init(directory: URL) {
        self.directory = directory
        var failed: Set<String> = []
        func load<Value: Decodable>(_ type: Value.Type, _ name: String) -> Value? {
            do {
                return try Self.read(type, from: directory.appending(path: name))
            } catch {
                NSLog("Could not read %@: %@", name, error.localizedDescription)
                failed.insert(name)
                return nil
            }
        }
        stored = (load(Settings.self, settingsFile) ?? Settings()).clamped

        let entries = load([Entry].self, recentsFile) ?? []
        recents = entries.compactMap(\.book)
        unreadable = failed
        // The next write will drop what could not be read, so a copy is kept.
        if recents.count < entries.count {
            Self.keepCopy(of: directory.appending(path: recentsFile))
        }
    }

    /// Lists the book as the latest read, and returns the saved place, or the start.
    public func opened(_ book: Book, at url: URL) throws -> Position {
        let webURL = isWebAddress(url) ? url : nil
        let bookmark = webURL == nil ? try url.bookmarkData() : Data()
        let navigator = Navigator(book: book)
        reading = (book.id, navigator)
        let place = navigator.clamp(recents.first { $0.id == book.id }?.place ?? bookStart)
        recents.removeAll { $0.id == book.id }
        recents.insert(
            RecentBook(
                id: book.id, title: book.title, bookmark: bookmark, place: place,
                lastOpened: .now, progress: navigator.progress(at: place).book, webURL: webURL),
            at: 0)
        write(recents, to: recentsFile)
        return place
    }

    public func savePlace(_ p: Position, bookID: String) {
        guard let index = recents.firstIndex(where: { $0.id == bookID }) else { return }
        var entry = recents[index]
        entry.place = p
        if let reading, reading.id == bookID {
            entry.place = reading.navigator.clamp(p)
            entry.progress = reading.navigator.progress(at: entry.place).book
        }
        guard entry.place != recents[index].place else { return }
        recents[index] = entry
        write(recents, to: recentsFile)
    }

    /// Forgets the book, its place and any copy kept of it. The reader's own file is not touched.
    public func remove(bookID: String) {
        recents.removeAll { $0.id == bookID }
        write(recents, to: recentsFile)
        if let file = cacheFile(for: bookID) {
            do {
                try FileManager.default.removeItem(at: file)
            } catch CocoaError.fileNoSuchFile {
                // Most books have no copy.
            } catch {
                NSLog("Could not delete %@: %@", file.lastPathComponent, error.localizedDescription)
            }
        }
    }

    /// Keeps what a web page's address gave. Not on the main actor, as it can be very large.
    public nonisolated func cacheResource(_ resource: FetchedResource, for bookID: String) {
        guard let file = cacheFile(for: bookID) else { return }
        do {
            try FileManager.default.createDirectory(
                at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
            // A binary property list holds the data as it is, where JSON would need base64.
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            try encoder.encode(CachedResource(resource)).write(to: file, options: .atomic)
        } catch {
            NSLog("Could not save %@: %@", file.lastPathComponent, error.localizedDescription)
        }
    }

    /// The copy kept of a web page, or nil if there is none that can be read.
    public nonisolated func cachedResource(for bookID: String) -> FetchedResource? {
        guard let file = cacheFile(for: bookID), let data = try? Data(contentsOf: file) else {
            return nil
        }
        return (try? PropertyListDecoder().decode(CachedResource.self, from: data))?.resource
    }

    /// Nil unless the id is a web page's. An id comes from a file that could say anything, such
    /// as "../x", so no other is made into a file name.
    private nonisolated func cacheFile(for bookID: String) -> URL? {
        guard bookID.wholeMatch(of: /url-[0-9a-fA-F]+/) != nil else { return nil }
        return directory.appending(path: cacheFolder).appending(path: "\(bookID).cache")
    }

    /// A `FetchedResource` as it is written.
    private struct CachedResource: Codable {
        let data: Data
        let finalURL: URL
        let mimeType, textEncodingName: String?

        init(_ resource: FetchedResource) {
            data = resource.data
            finalURL = resource.finalURL
            mimeType = resource.mimeType
            textEncodingName = resource.textEncodingName
        }

        var resource: FetchedResource {
            FetchedResource(
                data: data, finalURL: finalURL, mimeType: mimeType,
                textEncodingName: textEncodingName)
        }
    }

    /// An entry of the recent books file, empty if it makes no sense.
    private struct Entry: Decodable {
        let book: RecentBook?

        init(from decoder: Decoder) {
            book = try? RecentBook(from: decoder)
        }
    }

    /// Nil if there is no file, or if it makes no sense, in which case it is moved aside. Throws,
    /// leaving the file where it is, if it cannot be read or cannot be moved.
    private static func read<Value: Decodable>(_ type: Value.Type, from file: URL) throws -> Value? {
        let data: Data
        do {
            data = try Data(contentsOf: file)
        } catch CocoaError.fileReadNoSuchFile {
            return nil
        }
        do {
            return try JSONDecoder().decode(type, from: data)
        } catch {
            try FileManager.default.moveItem(at: file, to: asidePath(for: file))
            return nil
        }
    }

    /// The names ending in `.corrupt` for a file, in the order they are taken.
    private static func asidePaths(for file: URL) -> some Sequence<URL> {
        sequence(first: 1) { $0 + 1 }.lazy.map {
            file.appendingPathExtension($0 == 1 ? "corrupt" : "\($0).corrupt")
        }
    }

    /// The first of those names that no earlier file has taken.
    private static func asidePath(for file: URL) -> URL {
        asidePaths(for: file).first { !FileManager.default.fileExists(atPath: $0.path) }!
    }

    /// Copies the file aside, unless there is a copy of just this already.
    private static func keepCopy(of file: URL) {
        let kept = asidePaths(for: file).prefix { FileManager.default.fileExists(atPath: $0.path) }
        let isKept = kept.contains {
            FileManager.default.contentsEqual(atPath: file.path, andPath: $0.path)
        }
        if !isKept {
            try? FileManager.default.copyItem(at: file, to: asidePath(for: file))
        }
    }

    private func write(_ value: some Encodable, to name: String) {
        guard !unreadable.contains(name) else { return }
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(value)
                .write(to: directory.appending(path: name), options: .atomic)
        } catch {
            NSLog("Could not save %@: %@", name, error.localizedDescription)
        }
    }
}

extension KeyedDecodingContainer {
    /// Leaves `field` as it is if there is nothing readable under `key`.
    fileprivate func read<Value: Decodable>(_ key: Key, into field: inout Value) {
        if let value = try? decode(Value.self, forKey: key) { field = value }
    }
}

extension Comparable {
    fileprivate func clamped(to range: ClosedRange<Self>) -> Self {
        min(max(self, range.lowerBound), range.upperBound)
    }
}
