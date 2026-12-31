// Divides a book's paragraphs into chapters by its contents list, whatever format it came from.
import Foundation

/// How deep a contents list is followed.
let maxContentsDepth = 64

/// A contents entry placed in the text.
struct Mark {
    let title: String
    /// The file it starts in, where a book is made of files, and the index of its first
    /// paragraph. The index is nil if it leads nowhere.
    let file: String?
    let start: Int?
    let children: [Mark]
}

/// Whether an entry only groups chapters (a Part, or an entry wrapping the book): its children
/// start in different files, or one of them is such a group itself.
private func groupsChapters(_ mark: Mark) -> Bool {
    Set(mark.children.compactMap(\.file)).count > 1 || mark.children.contains(where: groupsChapters)
}

/// Where the chapters under an entry start. An entry is one chapter, unless it groups
/// chapters: then they are.
func chapterStarts(_ mark: Mark) -> [(start: Int, title: String)] {
    let below = mark.children.flatMap(chapterStarts)
    guard let start = mark.start else { return below }
    if !groupsChapters(mark) { return [(start, mark.title)] }
    // Text ahead of the first child, such as a Part's title page, stays under its name.
    return below.allSatisfy { start < $0.start } ? [(start, mark.title)] + below : below
}

/// Cuts the text into chapters, and returns the index of each one's first paragraph.
/// With no starts from the contents list, each of `fileStarts` starts one.
func divide(
    _ text: [Paragraph], fileStarts: some Sequence<Int>, at marked: [(start: Int, title: String)],
    bookTitle: String
) -> (chapters: [Chapter], starts: [Int]) {
    let end = text.count
    var titles: [Int: String] = [:]
    if marked.isEmpty {
        for start in fileStarts where start < end {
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
        let paragraphs = Array(text[bounds.0..<bounds.1])
        var title = titles[bounds.0] ?? ""
        if title.isEmpty {
            title = paragraphs.first { $0.kind == .heading }?.text ?? "Section \(index + 1)"
        }
        return Chapter(title: title, paragraphs: paragraphs)
    }
    return (chapters, starts)
}

/// The contents list as positions, in its own order.
func tocEntries(_ marks: [Mark], depth: Int, chapterStarts: [Int]) -> [TOCEntry] {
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
