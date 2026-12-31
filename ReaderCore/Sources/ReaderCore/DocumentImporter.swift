// Opens a local file as whichever format it holds, and decodes the bytes of a text file.
import Foundation

private enum Format {
    case epub, pdf
}

/// Reads a local document. Throws `ImportError`, or the system's own error if the file cannot be
/// read.
public func importDocument(at url: URL) throws -> Book {
    switch try format(of: url) {
    case .epub: try importEPUB(at: url)
    case .pdf: try importPDF(at: url)
    case nil: throw ImportError.unsupportedFormat
    }
}

/// Goes by the first bytes, and by the file's name only when they settle nothing: an EPUB or PDF
/// name on other contents then gets that format's own error.
private func format(of url: URL) throws -> Format? {
    let file = try FileHandle(forReadingFrom: url)
    defer { try? file.close() }
    let head = try file.read(upToCount: 1024) ?? Data()
    // An archive can hold a PDF near its start, so its own mark is looked for first.
    if head.starts(with: Data("PK".utf8)) { return .epub }
    if hasPDFHeader(head) { return .pdf }
    return switch url.pathExtension.lowercased() {
    case "epub": .epub
    case "pdf": .pdf
    default: nil
    }
}

// MARK: Text

/// Honours a byte order mark, then `charset` (what a server says the text is in), then the
/// document's own declaration, else tries UTF-8 and then Latin-1.
func decodeText(_ data: Data, charset: String? = nil) -> String {
    let marks: [([UInt8], String.Encoding)] = [
        ([0xEF, 0xBB, 0xBF], .utf8),
        ([0xFF, 0xFE], .utf16LittleEndian),
        ([0xFE, 0xFF], .utf16BigEndian),
    ]
    for (mark, encoding) in marks where data.starts(with: mark) {
        if let text = String(data: data.dropFirst(mark.count), encoding: encoding) { return text }
    }
    if let encoding = charset.flatMap(encoding(named:)), let text = String(data: data, encoding: encoding) {
        return text
    }
    if let encoding = declaredEncoding(data), let text = String(data: data, encoding: encoding) {
        return text
    }
    return String(data: data, encoding: .utf8)
        ?? String(data: data, encoding: .isoLatin1)
        ?? String(decoding: data, as: UTF8.self)
}

/// Decodes what was downloaded as a browser would: one bad byte does not make a UTF-8 page into
/// Latin-1, and names of narrower encodings stand for the wider ones that pages really use.
func decodeWebText(_ data: Data, charset: String? = nil) -> String {
    if data.starts(with: [0xEF, 0xBB, 0xBF]) { return String(decoding: data.dropFirst(3), as: UTF8.self) }
    if data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) { return decodeText(data) }
    for name in [charset?.lowercased(), declaredCharset(data)].compactMap({ $0 }) {
        let wider =
            switch name {
            case "utf-8", "utf8": "utf-8"
            case "iso-8859-1", "iso_8859-1", "latin1", "us-ascii", "ascii": "windows-1252"
            case "gb2312", "gbk": "gb18030"
            default: name
            }
        if wider == "utf-8" { return String(decoding: data, as: UTF8.self) }
        if let encoding = encoding(named: wider), let text = String(data: data, encoding: encoding) {
            return text
        }
    }
    // With nothing to go by, UTF-8 if nearly all that is not ASCII reads as it.
    let text = String(decoding: data, as: UTF8.self)
    var good = 0
    var bad = 0
    for scalar in text.unicodeScalars where !scalar.isASCII {
        if scalar == "\u{FFFD}" { bad += 1 } else { good += 1 }
    }
    if bad == 0 || bad * 10 <= good { return text }
    return String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) ?? text
}

/// The encoding named by an XML declaration or an HTML `meta` element.
func declaredEncoding(_ data: Data) -> String.Encoding? {
    declaredCharset(data).flatMap(encoding(named:))
}

/// The name it gives, in lower case.
private func declaredCharset(_ data: Data) -> String? {
    guard let head = String(data: data.prefix(4096), encoding: .isoLatin1),
        let match = head.firstMatch(
            of: /<(?:\?xml\s[^>]*?encoding|meta\s[^>]*?charset)\s*=\s*["']?([A-Za-z0-9._:\-]+)/
                .ignoresCase())
    else { return nil }
    let name = match.1.lowercased()
    // A declaration that reads as ASCII cannot be in a wider encoding, whatever it says.
    if name.hasPrefix("utf-16") || name.hasPrefix("utf-32") { return nil }
    return name
}

private func encoding(named name: String) -> String.Encoding? {
    let encoding = CFStringConvertIANACharSetNameToEncoding(name as CFString)
    if encoding == kCFStringEncodingInvalidId { return nil }
    return String.Encoding(rawValue: CFStringConvertEncodingToNSStringEncoding(encoding))
}
