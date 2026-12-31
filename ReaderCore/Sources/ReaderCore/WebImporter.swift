// Turns a web address into a Book: checks the address, downloads it and reads what comes back.
import CryptoKit
import Foundation
import os

/// The largest download.
private let maxDownloadSize = 200 * 1024 * 1024
/// The largest web page or text file, as all of it is parsed at once.
private let maxTextFileSize = 20 * 1024 * 1024

// MARK: Addresses

/// Reads what a reader typed or pasted as a web address, adding `https://` to a bare domain.
/// Nil if it is not one.
public func normalizeWebURL(_ input: String) -> URL? {
    let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
    // "localhost:8080" has a port where "mailto:someone" has a scheme.
    let hasPort = text.prefixMatch(of: /[^\/?#:@\s]+:[0-9]+(?=[\/?#]|$)/) != nil
    if !hasPort && text.prefixMatch(of: /[A-Za-z][A-Za-z0-9+.\-]*:/) != nil {
        return canonicalURL(text)
    }
    let authority = text.prefix { !"/?#".contains($0) }
    guard !text.contains(where: \.isWhitespace), !authority.contains("@"), isDomain(authority) else {
        return nil
    }
    return canonicalURL("https://" + text)
}

/// Whether a host, perhaps with a port, is written as one, and is not just a word.
private func isDomain(_ authority: Substring) -> Bool {
    if authority.hasPrefix("[") { return true }
    let host = authority.prefix { $0 != ":" }
    if host.lowercased() == "localhost" { return true }
    var labels = host.split(separator: ".", omittingEmptySubsequences: false)
    if labels.last?.isEmpty == true { labels.removeLast() }
    guard labels.count > 1, !labels.contains(where: \.isEmpty), let last = labels.last else { return false }
    return last.contains(where: \.isLetter) || labels.count == 4 && labels.allSatisfy { Int($0) != nil }
}

/// What a reader copied, if it is plainly a web address, so that it can be offered to them. Stricter
/// than what they may type: it must give its scheme, and be nothing but the address.
public func copiedWebAddress(_ text: String) -> String? {
    let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
    guard text.prefixMatch(of: /(?i)https?:\/\//) != nil, !text.contains(where: \.isWhitespace),
        normalizeWebURL(text) != nil
    else { return nil }
    return text
}

/// One spelling for the ways of writing an address: no fragment, default port or tracking items,
/// and the scheme and host in lower case. Nil unless it is http or https with a host.
private func canonicalURL(_ text: String) -> URL? {
    guard var parts = URLComponents(string: encodingAfterHost(text)),
        let scheme = parts.scheme?.lowercased(), scheme == "http" || scheme == "https",
        let host = parts.encodedHost, !host.isEmpty
    else { return nil }
    parts.scheme = scheme
    parts.encodedHost = host.lowercased()
    parts.fragment = nil
    if parts.port == (scheme == "http" ? 80 : 443) { parts.port = nil }
    if parts.percentEncodedPath.isEmpty { parts.percentEncodedPath = "/" }
    if let query = parts.percentEncodedQuery {
        let kept = query.split(separator: "&", omittingEmptySubsequences: false).filter { item in
            let name = item.prefix { $0 != "=" }.lowercased()
            return !name.hasPrefix("utm_") && name != "fbclid" && name != "gclid"
        }.joined(separator: "&")
        parts.percentEncodedQuery = kept.isEmpty ? nil : kept
    }
    return parts.url
}

/// Encodes what follows the host where it must be. Left to itself, Foundation also encodes the
/// `%` of what is encoded already, once anything else needs it.
private func encodingAfterHost(_ text: String) -> String {
    guard let scheme = text.range(of: "://"),
        let start = text[scheme.upperBound...].firstIndex(where: { "/?#".contains($0) })
    else { return text }
    var allowed = CharacterSet(charactersIn: "!$&'()*+,-./:;=?@_~%#")
    allowed.insert(charactersIn: "0123456789ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz")
    let rest = String(text[start...])
    return text[..<start] + (rest.addingPercentEncoding(withAllowedCharacters: allowed) ?? rest)
}

/// The id of the book at an address. It goes by the address asked for, so that a redirect which
/// changes from one visit to the next does not lose the reader's place.
public func webBookID(for url: URL) -> String {
    let address = canonicalURL(url.absoluteString)?.absoluteString ?? url.absoluteString
    return "url-" + SHA256.hash(data: Data(address.utf8)).map { String(format: "%02x", $0) }.joined()
}

// MARK: Downloading

/// What an address gave.
public struct FetchedResource: Sendable {
    public let data: Data
    /// Where it was in the end, after any redirects.
    public let finalURL: URL
    public let mimeType: String?
    public let textEncodingName: String?

    public init(data: Data, finalURL: URL, mimeType: String?, textEncodingName: String?) {
        self.data = data
        self.finalURL = finalURL
        self.mimeType = mimeType
        self.textEncodingName = textEncodingName
    }
}

public protocol URLFetcher: Sendable {
    func fetch(_ url: URL, maxBytes: Int) async throws -> FetchedResource
}

/// Downloads with `URLSession`, keeping no cookies or cache.
public struct SessionURLFetcher: URLFetcher {
    private let configuration: URLSessionConfiguration

    public init() {
        self.init(configuration: .ephemeral)
    }

    init(configuration: URLSessionConfiguration) {
        // The longest wait for more to arrive, not for the whole download.
        configuration.timeoutIntervalForRequest = 20
        self.configuration = configuration
    }

    public func fetch(_ url: URL, maxBytes: Int) async throws -> FetchedResource {
        var request = URLRequest(url: url, timeoutInterval: configuration.timeoutIntervalForRequest)
        request.setValue(
            "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 "
                + "(KHTML, like Gecko) FocusReader", forHTTPHeaderField: "User-Agent")
        request.setValue(
            "text/html,application/xhtml+xml,application/pdf,application/epub+zip,text/plain;q=0.9,"
                + "*/*;q=0.8", forHTTPHeaderField: "Accept")

        // A stream holds a result that comes early, and ends the wait if the task is cancelled.
        let (results, result) = AsyncStream.makeStream(of: Result<FetchedResource, ImportError>.self)
        let download = Download(url: url, maxBytes: maxBytes, result: result)
        let session = URLSession(configuration: configuration, delegate: download, delegateQueue: nil)
        // Stops a transfer still going, and lets go of the delegate.
        defer { session.invalidateAndCancel() }
        session.dataTask(with: request).resume()

        for await outcome in results {
            try Task.checkCancellation()
            return try outcome.get()
        }
        try Task.checkCancellation()
        throw ImportError.fetchFailed
    }
}

/// Collects one download. Its state is touched only on the session's queue, which is serial.
private final class Download: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private let url: URL
    private let maxBytes: Int
    private let result: AsyncStream<Result<FetchedResource, ImportError>>.Continuation
    private var data = Data()
    private var response: URLResponse?

    init(url: URL, maxBytes: Int, result: AsyncStream<Result<FetchedResource, ImportError>>.Continuation) {
        self.url = url
        self.maxBytes = maxBytes
        self.result = result
    }

    /// Only the first call counts, as the stream then ends.
    private func finish(_ outcome: Result<FetchedResource, ImportError>) {
        result.yield(outcome)
        result.finish()
    }

    func urlSession(
        _ session: URLSession, dataTask: URLSessionDataTask, didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        self.response = response
        let status = (response as? HTTPURLResponse)?.statusCode
        if let status, !(200..<300).contains(status) {
            finish(.failure(.httpError(status)))
        } else if response.expectedContentLength > maxBytes {
            finish(.failure(.tooLarge))
        } else {
            return completionHandler(.allow)
        }
        completionHandler(.cancel)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive chunk: Data) {
        if data.count + chunk.count > maxBytes {
            finish(.failure(.tooLarge))
            dataTask.cancel()
        } else {
            data.append(chunk)
        }
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        guard error == nil, let response else { return finish(.failure(.fetchFailed)) }
        // With no header, the type the system reports is its own guess.
        let header = (response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
        finish(
            .success(
                FetchedResource(
                    data: data, finalURL: response.url ?? url,
                    mimeType: header == nil ? nil : response.mimeType,
                    textEncodingName: response.textEncodingName)))
    }
}

// MARK: Importing

/// Downloads an http or https address and reads it. The resource is returned too, to be kept.
public func importURL(_ url: URL, fetcher: any URLFetcher = SessionURLFetcher()) async throws -> (
    book: Book, resource: FetchedResource
) {
    guard canonicalURL(url.absoluteString) != nil else { throw ImportError.invalidURL }
    let resource = try await fetcher.fetch(url, maxBytes: maxDownloadSize)
    try Task.checkCancellation()
    return (try importFetchedResource(resource, sourceURL: url), resource)
}

/// Reads the page at an address from the copy `kept` of it, or downloads it if there is none that
/// can be read. `downloaded` is what is then to be kept in its place.
public func importPage(
    _ url: URL, kept: FetchedResource?, fetcher: any URLFetcher = SessionURLFetcher()
) async throws -> (book: Book, downloaded: FetchedResource?) {
    if let kept, let book = try? importFetchedResource(kept, sourceURL: url) { return (book, nil) }
    // A copy that was given up on part way reads as one that cannot be.
    try Task.checkCancellation()
    let (book, resource) = try await importURL(url, fetcher: fetcher)
    return (book, resource)
}

/// Reads what was downloaded from `sourceURL`, whatever its format.
public func importFetchedResource(_ resource: FetchedResource, sourceURL: URL) throws -> Book {
    guard canonicalURL(sourceURL.absoluteString) != nil else { throw ImportError.invalidURL }
    if resource.data.count > maxDownloadSize { throw ImportError.tooLarge }
    let id = webBookID(for: sourceURL)
    var name = fileName(of: resource.finalURL)
    if name.isEmpty || name == "/" { name = resource.finalURL.host() ?? sourceURL.absoluteString }
    do {
        switch format(of: resource) {
        case .pdf: return try importPDF(data: resource.data, fileName: name, id: id)
        case .epub: return try importEPUB(data: resource.data, fileName: name, id: id)
        case .html: return try webPage(resource, id: id)
        case .text: return try plainText(resource, title: name, id: id)
        case nil: throw ImportError.unsupportedFormat
        }
    } catch let error as ImportError {
        throw error
    } catch let error as CancellationError {
        throw error
    } catch {
        // Whatever SwiftSoup could not make sense of.
        throw ImportError.damaged
    }
}

/// The last part of an address, without an extension that says what the file is. Another is part
/// of the name, as in "1512.03385".
func fileName(of url: URL) -> String {
    let known = ["epub", "htm", "html", "pdf", "txt", "xhtml"]
    return known.contains(url.pathExtension.lowercased())
        ? url.deletingPathExtension().lastPathComponent : url.lastPathComponent
}

private enum WebFormat {
    case pdf, epub, html, text
}

/// The bytes where they are unmistakable, then the type the server gave, and for a type that
/// says nothing the first bytes, the address's extension and whether it looks like a page.
private func format(of resource: FetchedResource) -> WebFormat? {
    let data = resource.data
    let isArchive = data.starts(with: Data("PK".utf8))
    let type = resource.mimeType?.prefix { $0 != ";" }.trimmingCharacters(in: .whitespaces).lowercased()
    // A page or a text file may mention the header near its top, so there it must come first.
    let isText = ["text/html", "application/xhtml+xml", "text/plain"].contains(type)
    // An archive can hold a PDF near its start.
    let isPDF = isText ? data.starts(with: Data("%PDF-".utf8)) : !isArchive && hasPDFHeader(data)
    if isPDF { return .pdf }
    switch type {
    case "application/pdf": return .pdf
    case "application/epub+zip": return .epub
    case "text/html", "application/xhtml+xml": return .html
    case "text/plain": return .text
    default: break
    }
    if isArchive { return .epub }
    switch resource.finalURL.pathExtension.lowercased() {
    case "pdf": return .pdf
    case "epub": return .epub
    case "htm", "html", "xhtml": return .html
    case "text", "txt": return .text
    default: return looksLikeHTML(data) ? .html : nil
    }
}

private func looksLikeHTML(_ data: Data) -> Bool {
    let head = decodeText(data.prefix(1024)).lowercased().drop { $0.isWhitespace }
    return head.hasPrefix("<")
        && ["<!doctype html", "<html", "<head", "<body"].contains { head.contains($0) }
}

private func webPage(_ resource: FetchedResource, id: String) throws -> Book {
    if resource.data.count > maxTextFileSize { throw ImportError.tooLarge }
    return try onDeepStack { checkCancelled in
        let html = decodeWebText(resource.data, charset: resource.textEncodingName)
        let article = try extractArticle(
            html: html, url: resource.finalURL, checkCancelled: checkCancelled)
        try checkCancelled()
        let (chapters, toc) = articleContents(
            title: article.title, paragraphs: article.paragraphs, headings: article.headings)
        return Book(id: id, title: article.title, chapters: chapters, toc: toc)
    }
}

/// Runs `work` on a thread with room to walk a deeply nested page, which the small stack of a
/// task's thread does not have. The caller waits, and passes on the cancelling of its task.
private func onDeepStack(
    _ work: @escaping @Sendable (_ checkCancelled: () throws -> Void) throws -> Book
) throws -> Book {
    let cancelled = OSAllocatedUnfairLock(initialState: Task.isCancelled)
    let outcome = OSAllocatedUnfairLock<Result<Book, any Error>?>(initialState: nil)
    let done = DispatchSemaphore(value: 0)
    let thread = Thread {
        let result = Result {
            try work { if cancelled.withLock({ $0 }) { throw CancellationError() } }
        }
        outcome.withLock { $0 = result }
        done.signal()
    }
    thread.stackSize = 8 * 1024 * 1024
    thread.qualityOfService = Thread.current.qualityOfService
    thread.start()
    while done.wait(timeout: .now() + 0.05) == .timedOut {
        if Task.isCancelled { cancelled.withLock { $0 = true } }
    }
    return try outcome.withLock { $0! }.get()
}

/// Blank lines part the paragraphs; the breaks within one are only where its lines were wrapped.
private func plainText(_ resource: FetchedResource, title: String, id: String) throws -> Book {
    if resource.data.count > maxTextFileSize { throw ImportError.tooLarge }
    let lines = decodeWebText(resource.data, charset: resource.textEncodingName)
        .split(omittingEmptySubsequences: false, whereSeparator: \.isNewline)
        .map { $0.split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    let paragraphs = lines.split(separator: "").map { Paragraph(text: $0.joined(separator: " ")) }
    guard paragraphs.contains(where: { !$0.words.isEmpty }) else { throw ImportError.noReadableText }
    return Book(
        id: id, title: title, chapters: [Chapter(title: title, paragraphs: paragraphs)],
        toc: [TOCEntry(title: title, depth: 0, position: Position(chapter: 0, paragraph: 0, word: 0))])
}
