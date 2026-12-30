// Turns an EPUB file into a Book: reading order from the spine, chapters from the contents list.
import CryptoKit
import Foundation
import SwiftSoup
import ZIPFoundation

public enum ImportError: Error, Equatable {
    case notAnEPUB, damaged, copyProtected, noReadableText
}

/// The most that a book's files may unpack to, taken together.
private let maxTotalSize = 200 * 1024 * 1024

/// Reads an EPUB 2 or 3 file, writing nothing to disk. The book's id is the file's SHA-256.
/// Throws `ImportError`, or the system's own error if the file cannot be read.
public func importEPUB(at url: URL) throws -> Book {
    try importEPUB(at: url, maxTextSize: maxTotalSize)
}

/// The same with another limit on all the text together, so that a test need not reach the real one.
func importEPUB(at url: URL, maxTextSize: Int) throws -> Book {
    let data = try Data(contentsOf: url, options: .mappedIfSafe)
    do {
        let name = url.deletingPathExtension().lastPathComponent
        return try readBook(data, fileName: name, maxTextSize: maxTextSize)
    } catch let error as ImportError {
        throw error
    } catch {
        // Whatever ZIPFoundation or SwiftSoup could not make sense of.
        throw ImportError.damaged
    }
}

private func readBook(_ data: Data, fileName: String, maxTextSize: Int) throws -> Book {
    let files = try BookFiles(data, maxTextSize: maxTextSize)
    let package = try Package(files)
    try checkProtection(files, package)

    let contents = try readContents(files, package)
    let text = try readText(files, package, linked: linkedFiles(contents))
    let marks = contents.map { mark($0, in: text) }
    let title = package.title ?? fileName
    let (chapters, starts) = divide(text, at: marks.flatMap(chapterStarts), bookTitle: title)
    var toc = tocEntries(marks, depth: 0, chapterStarts: starts)
    // Without a usable contents list, the chapters are all there is to list.
    if toc.isEmpty {
        toc = chapters.enumerated().map { index, chapter in
            TOCEntry(
                title: chapter.title, depth: 0,
                position: Position(chapter: index, paragraph: 0, word: 0))
        }
    }
    let id = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    return Book(id: id, title: title, chapters: chapters, toc: toc)
}

// MARK: The files in the archive

/// Where a link leads: a file in the book, and perhaps an element in it.
private struct Link {
    let file: String
    let fragment: String?
}

private let maxFileSize = 50 * 1024 * 1024

/// The files of a book, held in memory.
private final class BookFiles {
    private let archive: Archive
    private var entries: [String: Entry] = [:]
    private var namesByLowercase: [String: String] = [:]
    /// How much more text may be unpacked.
    private var allowance: Int

    init(_ data: Data, maxTextSize: Int) throws {
        allowance = maxTextSize
        guard data.starts(with: Data("PK".utf8)) else { throw ImportError.notAnEPUB }
        archive = try Archive(data: data, accessMode: .read)
        for entry in archive {
            // EPUB names are UTF-8, even where the archive does not say so.
            let utf8 = entry.path(using: .utf8)
            let name = utf8.isEmpty ? entry.path : utf8
            entries[name] = entry
            namesByLowercase[name.lowercased()] = name
        }
    }

    /// The name of the file at `path`, ignoring letter case if need be.
    func name(matching path: String) -> String? {
        entries[path] != nil ? path : namesByLowercase[path.lowercased()]
    }

    /// Resolves a percent-encoded link found in the file `base`. Nil if the book has no
    /// such file.
    func link(_ href: String, from base: String) -> Link? {
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
            .map { $0.removingPercentEncoding ?? String($0) }
        var path = base
        if let relative = parts.first, !relative.isEmpty {
            var segments = relative.hasPrefix("/") ? [] : base.split(separator: "/").dropLast()
            for segment in relative.split(separator: "/") {
                switch segment {
                case ".": break
                case "..": _ = segments.popLast()
                default: segments.append(segment)
                }
            }
            path = segments.joined(separator: "/")
        }
        guard let file = name(matching: path) else { return nil }
        return Link(file: file, fragment: parts.count > 1 ? parts[1] : nil)
    }

    func text(_ name: String) throws -> String {
        guard let entry = entries[name], entry.uncompressedSize <= maxFileSize else {
            throw ImportError.damaged
        }
        var data = Data()
        let limit = min(maxFileSize, allowance)
        let checksum = try archive.extract(entry) { chunk in
            data.append(chunk)
            // The size the archive declares can be a lie.
            if data.count > limit { throw ImportError.damaged }
        }
        guard checksum == entry.checksum else { throw ImportError.damaged }
        allowance -= data.count
        return decodeText(data)
    }
}

/// Honours a byte order mark or a declared encoding, else tries UTF-8 and then Latin-1.
private func decodeText(_ data: Data) -> String {
    let marks: [([UInt8], String.Encoding)] = [
        ([0xEF, 0xBB, 0xBF], .utf8),
        ([0xFF, 0xFE], .utf16LittleEndian),
        ([0xFE, 0xFF], .utf16BigEndian),
    ]
    for (mark, encoding) in marks where data.starts(with: mark) {
        if let text = String(data: data.dropFirst(mark.count), encoding: encoding) { return text }
    }
    if let encoding = declaredEncoding(data), let text = String(data: data, encoding: encoding) {
        return text
    }
    return String(data: data, encoding: .utf8)
        ?? String(data: data, encoding: .isoLatin1)
        ?? String(decoding: data, as: UTF8.self)
}

/// The encoding named by an XML declaration or an HTML `meta` element.
private func declaredEncoding(_ data: Data) -> String.Encoding? {
    guard let head = String(data: data.prefix(4096), encoding: .isoLatin1),
        let match = head.firstMatch(
            of: /<(?:\?xml\s[^>]*?encoding|meta\s[^>]*?charset)\s*=\s*["']?([A-Za-z0-9._:\-]+)/
                .ignoresCase())
    else { return nil }
    let name = match.1.lowercased()
    // A declaration that reads as ASCII cannot be in a wider encoding, whatever it says.
    if name.hasPrefix("utf-16") || name.hasPrefix("utf-32") { return nil }
    let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
    if encoding == kCFStringEncodingInvalidId { return nil }
    return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
}

// MARK: XML

private func parseXML(_ text: String) throws -> Document {
    try SwiftSoup.parse(text, "", Parser.xmlParser())
}

extension Element {
    /// The tag name without its namespace prefix.
    fileprivate var localName: Substring {
        tagName().split(separator: ":").last ?? ""
    }

    fileprivate func descendants(_ name: String) throws -> [Element] {
        try getAllElements().array().filter { $0.localName == name }
    }

    fileprivate func childElements(_ name: String) -> [Element] {
        children().array().filter { $0.localName == name }
    }

    /// The space-separated values of an attribute.
    fileprivate func tokens(_ attribute: String) throws -> [Substring] {
        try attr(attribute).split(whereSeparator: \.isWhitespace)
    }
}

// MARK: The package document

private struct ManifestItem {
    /// Nil if the archive lacks the file.
    let file: String?
    let mediaType: String
    let properties: [Substring]
}

private struct Package {
    let title: String?
    let manifest: [ManifestItem]
    let spine: [(item: ManifestItem, linear: Bool)]
    let navFile: String?
    let ncxFile: String?

    init(_ files: BookFiles) throws {
        guard let container = files.name(matching: "META-INF/container.xml") else {
            throw ImportError.notAnEPUB
        }
        guard let rootfile = try parseXML(files.text(container)).descendants("rootfile").first,
            let path = try files.link(rootfile.attr("full-path"), from: "")?.file
        else { throw ImportError.damaged }

        let document = try parseXML(files.text(path))
        var manifest: [ManifestItem] = []
        var byID: [String: ManifestItem] = [:]
        for element in try document.descendants("item") {
            let item = ManifestItem(
                file: try files.link(element.attr("href"), from: path)?.file,
                mediaType: try element.attr("media-type").lowercased(),
                properties: try element.tokens("properties"))
            manifest.append(item)
            byID[try element.attr("id")] = item
        }
        let spineElement = try document.descendants("spine").first
        spine = try (spineElement?.childElements("itemref") ?? []).compactMap { reference in
            guard let item = try byID[reference.attr("idref")] else { return nil }
            return (item, try reference.attr("linear") != "no")
        }
        self.manifest = manifest
        navFile = manifest.first { $0.properties.contains("nav") }?.file
        ncxFile =
            try byID[spineElement?.attr("toc") ?? ""]?.file
            ?? manifest.first { $0.mediaType == "application/x-dtbncx+xml" }?.file
        let name = try document.descendants("metadata").first?.descendants("title").first?.text()
        title = name?.isEmpty == false ? name : nil
    }
}

// MARK: Copy protection

/// Algorithms that only scramble embedded fonts, which are not shown anyway.
private let fontObfuscation: Set<String> = [
    "http://www.idpf.org/2008/embedding",
    "http://ns.adobe.com/pdf/enc#RC",
]

/// Throws if any text is encrypted, or anything at all under a rights management scheme.
private func checkProtection(_ files: BookFiles, _ package: Package) throws {
    guard let encryption = files.name(matching: "META-INF/encryption.xml") else { return }
    var encrypted: [String] = []
    var anyEncrypted = false
    for data in try parseXML(files.text(encryption)).descendants("EncryptedData") {
        let algorithm = try data.descendants("EncryptionMethod").first?.attr("Algorithm")
        if fontObfuscation.contains(algorithm ?? "") { continue }
        anyEncrypted = true
        for reference in try data.descendants("CipherReference") {
            // These links are relative to the root of the archive.
            if let link = try files.link(reference.attr("URI"), from: "") {
                encrypted.append(link.file)
            }
        }
    }
    let managed = ["META-INF/rights.xml", "META-INF/sinf.xml"]
        .contains { files.name(matching: $0) != nil }
    let documents = package.manifest.filter {
        $0.mediaType.contains("html") || $0.mediaType == "application/x-dtbncx+xml"
    }
    let content = Set((documents + package.spine.map(\.item)).compactMap(\.file))
    if managed && anyEncrypted || encrypted.contains(where: content.contains) {
        throw ImportError.copyProtected
    }
}

// MARK: The contents list

private let maxContentsDepth = 64

private struct ContentsEntry {
    let title: String
    let link: Link?
    let children: [ContentsEntry]
}

/// The EPUB 3 nav document's list, or else the EPUB 2 NCX's. Empty if neither leads anywhere.
private func readContents(_ files: BookFiles, _ package: Package) throws -> [ContentsEntry] {
    let spineFiles = Set(package.spine.compactMap(\.item.file))
    func leadsIntoTheBook(_ entries: [ContentsEntry]) -> Bool {
        !spineFiles.isDisjoint(with: linkedFiles(entries))
    }
    if let file = package.navFile {
        let entries = try readNav(files, file)
        if leadsIntoTheBook(entries) { return entries }
    }
    if let file = package.ncxFile {
        let entries = try readNCX(files, file)
        if leadsIntoTheBook(entries) { return entries }
    }
    return []
}

private func linkedFiles(_ entries: [ContentsEntry]) -> Set<String> {
    entries.reduce(into: []) { files, entry in
        if let link = entry.link { files.insert(link.file) }
        files.formUnion(linkedFiles(entry.children))
    }
}

private func readNav(_ files: BookFiles, _ file: String) throws -> [ContentsEntry] {
    let navs = try SwiftSoup.parse(files.text(file)).select("nav").array()
    // A nav of another type lists pages or landmarks.
    let contents =
        try navs.first {
            try $0.tokens("epub:type").contains("toc") || $0.tokens("role").contains("doc-toc")
        } ?? navs.first { !$0.hasAttr("epub:type") }

    func entries(_ list: Element) throws -> [ContentsEntry] {
        try list.children().array().filter { $0.tagName() == "li" }.map { item in
            let label = item.children().array().filter { $0.tagName() != "ol" }
            let anchor = try label.lazy.compactMap { try $0.select("a[href]").first() }.first
            return ContentsEntry(
                title: try anchor?.text() ?? label.map { try $0.text() }.joined(separator: " "),
                link: try anchor.flatMap { try files.link($0.attr("href"), from: file) },
                children: try item.select("ol").first().map(entries) ?? [])
        }
    }
    return try contents?.select("ol").first().map(entries) ?? []
}

private func readNCX(_ files: BookFiles, _ file: String) throws -> [ContentsEntry] {
    func entries(_ parent: Element, depth: Int) throws -> [ContentsEntry] {
        // The XML parser sets no limit of its own, and unchecked nesting overflows the stack.
        if depth > maxContentsDepth { throw ImportError.damaged }
        return try parent.childElements("navPoint").map { point in
            let content = point.childElements("content").first
            return ContentsEntry(
                title: try point.childElements("navLabel").first?.text() ?? "",
                link: try content.flatMap { try files.link($0.attr("src"), from: file) },
                children: try entries(point, depth: depth + 1))
        }
    }
    let map = try parseXML(files.text(file)).descendants("navMap").first
    return try map.map { try entries($0, depth: 0) } ?? []
}

// MARK: The text

/// The paragraphs of the whole book in reading order, before they are divided into chapters.
private struct BookText {
    var paragraphs: [Paragraph] = []
    /// The index of each file's first paragraph.
    var fileStarts: [String: Int] = [:]
    var anchors: [String: [String: Int]] = [:]

    /// The paragraph a link points at, or the next one. Nil if the file is not part of
    /// the text or nothing follows.
    func index(of link: Link) -> Int? {
        guard let start = fileStarts[link.file] else { return nil }
        let index = link.fragment.flatMap { anchors[link.file]?[$0] } ?? start
        return index < paragraphs.count ? index : nil
    }
}

/// Reads the spine. Items marked as outside the reading order are left out unless the
/// contents list links to them.
private func readText(_ files: BookFiles, _ package: Package, linked: Set<String>) throws
    -> BookText
{
    var text = BookText()
    for (item, linear) in package.spine
    where linear || item.file.map(linked.contains) == true {
        guard let file = item.file else { throw ImportError.damaged }
        let isPicture = item.mediaType.hasPrefix("image/") && item.mediaType != "image/svg+xml"
        if isPicture || text.fileStarts[file] != nil { continue }
        let (paragraphs, anchors) = try extractParagraphs(html: files.text(file))
        let start = text.paragraphs.count
        text.fileStarts[file] = start
        text.anchors[file] = anchors.mapValues { $0 + start }
        text.paragraphs += paragraphs
    }
    guard text.paragraphs.contains(where: { !$0.words.isEmpty }) else {
        throw ImportError.noReadableText
    }
    return text
}

// MARK: Chapters

/// A contents entry placed in the text.
private struct Mark {
    let title: String
    /// The file it starts in, and the index of its first paragraph. Nil if it leads nowhere.
    let file: String?
    let start: Int?
    let children: [Mark]
}

/// An entry that leads nowhere itself takes the place of its first child that leads somewhere.
private func mark(_ entry: ContentsEntry, in text: BookText) -> Mark {
    let children = entry.children.map { mark($0, in: text) }
    if let link = entry.link, let start = text.index(of: link) {
        return Mark(title: entry.title, file: link.file, start: start, children: children)
    }
    let first = children.first { $0.start != nil }
    return Mark(title: entry.title, file: first?.file, start: first?.start, children: children)
}

/// Whether an entry only groups chapters (a Part, or an entry wrapping the book): its children
/// start in different files, or one of them is such a group itself.
private func groupsChapters(_ mark: Mark) -> Bool {
    Set(mark.children.compactMap(\.file)).count > 1 || mark.children.contains(where: groupsChapters)
}

/// Where the chapters under an entry start. An entry is one chapter, unless it groups
/// chapters: then they are.
private func chapterStarts(_ mark: Mark) -> [(start: Int, title: String)] {
    let below = mark.children.flatMap(chapterStarts)
    guard let start = mark.start else { return below }
    if !groupsChapters(mark) { return [(start, mark.title)] }
    // Text ahead of the first child, such as a Part's title page, stays under its name.
    return below.allSatisfy { start < $0.start } ? [(start, mark.title)] + below : below
}

/// Cuts the text into chapters, and returns the index of each one's first paragraph.
/// With no starts from the contents list, each file is a chapter.
private func divide(_ text: BookText, at marked: [(start: Int, title: String)], bookTitle: String)
    -> (chapters: [Chapter], starts: [Int])
{
    let end = text.paragraphs.count
    var titles: [Int: String] = [:]
    if marked.isEmpty {
        for start in text.fileStarts.values where start < end {
            titles[start] = ""
        }
    } else {
        // Of several entries at one place, the first names the chapter.
        for (start, title) in marked where titles[start] == nil {
            titles[start] = title
        }
        if titles[0] == nil { titles[0] = bookTitle }
    }
    let starts = titles.keys.sorted()
    let chapters = zip(starts, starts.dropFirst() + [end]).enumerated().map { index, bounds in
        let paragraphs = Array(text.paragraphs[bounds.0..<bounds.1])
        var title = titles[bounds.0] ?? ""
        if title.isEmpty {
            title = paragraphs.first { $0.kind == .heading }?.text ?? "Section \(index + 1)"
        }
        return Chapter(title: title, paragraphs: paragraphs)
    }
    return (chapters, starts)
}

/// The contents list as positions, in its own order.
private func tocEntries(_ marks: [Mark], depth: Int, chapterStarts: [Int]) -> [TOCEntry] {
    marks.flatMap { mark in
        var entries: [TOCEntry] = []
        if let start = mark.start, !mark.title.isEmpty,
            let chapter = chapterStarts.lastIndex(where: { $0 <= start })
        {
            let position = Position(
                chapter: chapter, paragraph: start - chapterStarts[chapter], word: 0)
            entries.append(TOCEntry(title: mark.title, depth: depth, position: position))
        }
        return entries
            + tocEntries(mark.children, depth: depth + 1, chapterStarts: chapterStarts)
    }
}
