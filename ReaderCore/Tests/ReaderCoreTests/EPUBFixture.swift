// Builds small EPUBs in code, so that tests can say what is in a book.
import Foundation
import ZIPFoundation

@testable import ReaderCore

/// A book laid out as `OEBPS/content.opf`, with documents in `OEBPS/Text`.
struct EPUBFixture {
    struct Document {
        /// The file name inside `OEBPS/Text`, not percent-encoded.
        var name: String
        /// What goes inside `<body>`.
        var body: String
        var linear = true
        var inSpine = true
        /// The whole file, when the bytes themselves matter.
        var data: Data?

        init(
            _ name: String, _ body: String = "", linear: Bool = true, inSpine: Bool = true,
            data: Data? = nil
        ) {
            self.name = name
            self.body = body
            self.linear = linear
            self.inSpine = inSpine
            self.data = data
        }
    }

    /// A contents entry. Links are relative to the nav or NCX file, which is in `OEBPS`.
    struct Entry {
        var title: String
        var href: String?
        var children: [Entry]

        init(_ title: String, _ href: String? = nil, _ children: [Entry] = []) {
            self.title = title
            self.href = href
            self.children = children
        }
    }

    var title: String? = "The Book"
    var documents: [Document]
    /// The EPUB 3 contents list.
    var nav: [Entry]?
    /// The EPUB 2 contents list.
    var ncx: [Entry]?
    /// Files added as they are, by full path in the archive. They replace generated ones.
    var files: [String: Data] = [:]
    /// How every file but `mimetype` is packed.
    var compression = CompressionMethod.deflate

    /// Writes the book to a temporary file, imports it and removes it again.
    func importBook() throws -> Book {
        try withTemporaryFile(data()) { try importEPUB(at: $0) }
    }

    func data() throws -> Data {
        var all: [String: Data] = [
            "META-INF/container.xml": Data(
                """
                <?xml version="1.0"?>
                <container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
                  <rootfiles>
                    <rootfile full-path="OEBPS/content.opf" media-type="application/oebps-package+xml"/>
                  </rootfiles>
                </container>
                """.utf8),
            "OEBPS/content.opf": Data(package.utf8),
        ]
        for document in documents {
            all["OEBPS/Text/\(document.name)"] = document.data ?? Data(xhtml(document.body).utf8)
        }
        if let nav {
            all["OEBPS/nav.xhtml"] = Data(
                xhtml(
                    """
                    <nav epub:type="toc"><h1>Contents</h1>\(list(nav))</nav>
                    """
                ).utf8)
        }
        if let ncx {
            all["OEBPS/toc.ncx"] = Data(
                """
                <?xml version="1.0" encoding="UTF-8"?>
                <ncx xmlns="http://www.daisy.org/z3986/2005/ncx/" version="2005-1">
                  <docTitle><text>Ignored</text></docTitle>
                  <navMap>\(points(ncx))</navMap>
                </ncx>
                """.utf8)
        }
        all.merge(files) { _, given in given }

        let archive = try Archive(accessMode: .create)
        try add("mimetype", Data("application/epub+zip".utf8), to: archive, compression: .none)
        for (path, contents) in all.sorted(by: { $0.key < $1.key }) {
            try add(path, contents, to: archive, compression: compression)
        }
        return archive.data!
    }

    private func add(
        _ path: String, _ contents: Data, to archive: Archive,
        compression: CompressionMethod
    ) throws {
        try archive.addEntry(
            with: path, type: .file, uncompressedSize: Int64(contents.count),
            compressionMethod: compression
        ) { position, size in
            contents.subdata(in: Int(position)..<Int(position) + size)
        }
    }

    private var package: String {
        var manifest: [String] = []
        var spine: [String] = []
        for (index, document) in documents.enumerated() {
            let href = document.name.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed)!
            manifest.append(
                #"<item id="d\#(index)" href="Text/\#(href)" media-type="application/xhtml+xml"/>"#)
            if document.inSpine {
                let linear = document.linear ? "" : #" linear="no""#
                spine.append(#"<itemref idref="d\#(index)"\#(linear)/>"#)
            }
        }
        if nav != nil {
            manifest.append(
                """
                <item id="nav" href="nav.xhtml" properties="nav" media-type="application/xhtml+xml"/>
                """)
        }
        if ncx != nil {
            manifest.append(
                #"<item id="ncx" href="toc.ncx" media-type="application/x-dtbncx+xml"/>"#)
        }
        let titleElement = title.map { "<dc:title>\(escaped($0))</dc:title>" } ?? ""
        return """
            <?xml version="1.0" encoding="UTF-8"?>
            <package xmlns="http://www.idpf.org/2007/opf" version="\(nav == nil ? "2.0" : "3.0")">
              <metadata xmlns:dc="http://purl.org/dc/elements/1.1/">\(titleElement)</metadata>
              <manifest>\(manifest.joined())</manifest>
              <spine\(ncx == nil ? "" : #" toc="ncx""#)>\(spine.joined())</spine>
            </package>
            """
    }

    private func xhtml(_ body: String) -> String {
        """
        <?xml version="1.0" encoding="UTF-8"?>
        <!DOCTYPE html>
        <html xmlns="http://www.w3.org/1999/xhtml" xmlns:epub="http://www.idpf.org/2007/ops">
        <head><title/></head>
        <body>\(body)</body>
        </html>
        """
    }

    private func list(_ entries: [Entry]) -> String {
        let items = entries.map { entry in
            let label =
                entry.href.map { #"<a href="\#(escaped($0))">\#(escaped(entry.title))</a>"# }
                ?? "<span>\(escaped(entry.title))</span>"
            return "<li>\(label)\(entry.children.isEmpty ? "" : list(entry.children))</li>"
        }
        return "<ol>\(items.joined())</ol>"
    }

    private func points(_ entries: [Entry]) -> String {
        entries.map { entry in
            let content = entry.href.map { #"<content src="\#(escaped($0))"/>"# } ?? ""
            return """
                <navPoint><navLabel><text>\(escaped(entry.title))</text></navLabel>\
                \(content)\(points(entry.children))</navPoint>
                """
        }.joined()
    }

    private func escaped(_ text: String) -> String {
        text.replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

/// Runs `body` on a file holding `data`, then removes the file.
func withTemporaryFile<Result>(
    _ data: Data, name: String = UUID().uuidString, extension ext: String = "epub",
    _ body: (URL) throws -> Result
) throws -> Result {
    let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: folder) }
    let url = folder.appending(path: "\(name).\(ext)")
    try data.write(to: url)
    return try body(url)
}
