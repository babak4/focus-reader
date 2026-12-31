import Foundation
import Testing

@testable import ReaderCore

private struct MockURLFetcher: URLFetcher {
    var result: Result<FetchedResource, ImportError>

    func fetch(_ url: URL, maxBytes: Int) async throws -> FetchedResource {
        try result.get()
    }
}

private func url(_ address: String) -> URL { URL(string: address)! }

private func resource(
    _ data: Data, _ type: String?, at address: String = "https://example.com/files/name.bin",
    charset: String? = nil
) -> FetchedResource {
    FetchedResource(data: data, finalURL: url(address), mimeType: type, textEncodingName: charset)
}

private func text(_ book: Book) -> [String] {
    book.chapters.flatMap(\.paragraphs).map(\.text)
}

private let pdf = PDFFixture(pages: [drawnLines(["Words in a PDF."])]).data()
private let epub = try! EPUBFixture(documents: [.init("one.xhtml", "<p>Words in an EPUB.</p>")]).data()
private let html = Data("<!DOCTYPE html><title>Page</title><p>Words on a page.</p>".utf8)

struct WebAddressTests {
    @Test(arguments: [
        ("example.com/post", "https://example.com/post"),
        ("  example.com \n", "https://example.com/"),
        ("HTTP://Example.COM:80/A?b=1#part", "http://example.com/A?b=1"),
        ("https://example.com:443", "https://example.com/"),
        ("localhost:8080/x", "https://localhost:8080/x"),
        ("example.com:8080/x", "https://example.com:8080/x"),
        ("127.0.0.1/x", "https://127.0.0.1/x"),
        ("https://a.com/p?z=2&utm_source=x&a=%20&fbclid=1&gclid=2&q", "https://a.com/p?z=2&a=%20&q"),
        ("https://a.com/p?utm_medium=x", "https://a.com/p"),
        ("https://a.com/é?q=a%20b", "https://a.com/%C3%A9?q=a%20b"),
        ("bücher.example/x", "https://xn--bcher-kva.example/x"),
        ("https://a.com/p?a[]=%20&b=%C3%A9", "https://a.com/p?a%5B%5D=%20&b=%C3%A9"),
        ("https://a.com/%C3%A9[1]?q=[%20]", "https://a.com/%C3%A9%5B1%5D?q=%5B%20%5D"),
        ("https://[::1]:8080/a[]?x=%20", "https://[::1]:8080/a%5B%5D?x=%20"),
        ("[::1]/x", "https://[::1]/x"),
    ])
    func anAddressIsWrittenOneWay(input: String, address: String) {
        #expect(normalizeWebURL(input)?.absoluteString == address)
    }

    @Test(arguments: [
        "", "hello", "hello world", "javascript:alert(1)", "mailto:a@b.c", "a@b.com", "file:///x",
        "ftp://example.com/x", "https://", "1.5",
    ])
    func otherTextIsNotAnAddress(input: String) {
        #expect(normalizeWebURL(input) == nil)
    }

    @Test(arguments: [
        "https://Example.com/post#part", "https://example.com:443/post?utm_source=a",
        "https://example.com/post?fbclid=1",
    ])
    func theSameAddressGivesTheSameID(address: String) {
        #expect(webBookID(for: url(address)) == webBookID(for: url("https://example.com/post")))
    }

    @Test func theIDIsADigestOfTheAddress() {
        #expect(webBookID(for: url("https://example.com/")).wholeMatch(of: /url-[0-9a-f]{64}/) != nil)
        let (one, other) = (url("https://a.com/?a=1&b=2"), url("https://a.com/?b=2&a=1"))
        #expect(webBookID(for: one) != webBookID(for: other))
    }
}

struct CopiedAddressTests {
    @Test(arguments: ["https://example.com/post", " HTTP://example.com \n"])
    func aCopiedWebAddressIsOffered(copied: String) {
        #expect(copiedWebAddress(copied) == copied.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    @Test(arguments: [
        "", "example.com/post", "ftp://example.com", "https://", "https://a.com and more",
        "https://a.com/one\nhttps://a.com/two", "see https://a.com",
    ])
    func otherCopiedTextIsNot(copied: String) {
        #expect(copiedWebAddress(copied) == nil)
    }
}

struct WebTextTests {
    private let word = "Curaçao “quoted” — naïve"

    @Test(arguments: ["utf-8", nil])
    func aBadByteDoesNotSpoilAUTF8Page(charset: String?) {
        let data = Data(String(repeating: word, count: 5).utf8) + Data([0xFF])
        #expect(decodeWebText(data, charset: charset).hasPrefix(word))
    }

    @Test func aDeclaredUTF8PageIsReadAsOneWhateverIsInIt() {
        let data = Data("<meta charset=utf-8>é ".utf8) + Data([0xE9, 0xE9, 0xE9])
        #expect(decodeWebText(data).contains(">é "))
    }

    @Test(arguments: ["iso-8859-1", "latin1", "US-ASCII", nil])
    func narrowEncodingsAreReadAsWindows1252(charset: String?) {
        let data = Data([0x93, 0x63, 0x61, 0x66, 0xE9, 0x94])
        #expect(decodeWebText(data, charset: charset) == "“café”")
    }

    @Test(arguments: ["gb2312", "gbk"])
    func chineseNamesStandForTheWidestOfThem(charset: String) {
        // "€" as GB18030 writes it, which neither of the others has.
        #expect(decodeWebText(Data([0xD6, 0xD0, 0xA2, 0xE3]), charset: charset) == "中€")
    }

    @Test func otherPathsDecodeAsBefore() {
        #expect(decodeText(Data([0x93, 0xE9])) == "\u{93}é")
    }
}

struct WebImporterTests {
    private let source = url("https://example.com/asked")
    private let offline = MockURLFetcher(result: .failure(.fetchFailed))

    private func imported(_ resource: FetchedResource) throws -> Book {
        try importFetchedResource(resource, sourceURL: source)
    }

    @Test(
        arguments: [
            (pdf, "application/pdf", "Words in a PDF."),
            (pdf, "text/html", "Words in a PDF."),
            (epub, "application/epub+zip", "Words in an EPUB."),
            (epub, "application/octet-stream", "Words in an EPUB."),
            (html, "text/html", "Words on a page."),
            (html, "application/xhtml+xml", "Words on a page."),
            (html, nil, "Words on a page."),
            (html, "application/x-unknown", "Words on a page."),
            (Data("Plain words.".utf8), "text/plain", "Plain words."),
        ] as [(Data, String?, String)])
    func eachFormatIsRead(data: Data, type: String?, words: String) throws {
        let book = try imported(resource(data, type))
        #expect(text(book) == [words])
        #expect(book.id == webBookID(for: source))
    }

    @Test(arguments: ["text/html", "text/plain", "application/xhtml+xml"])
    func aPageThatMentionsThePDFHeaderIsNotAPDF(type: String) throws {
        let data = Data("<!DOCTYPE html><title>Page</title><p>A file opens with %PDF-1.7 first.</p>".utf8)
        #expect(text(try imported(resource(data, type))).joined().contains("%PDF-1.7"))
    }

    @Test func theAddressSettlesAGenericType() throws {
        let data = Data("Plain words.".utf8)
        let book = try imported(resource(data, "application/octet-stream", at: "https://a.com/notes.txt"))
        #expect(text(book) == ["Plain words."])
    }

    @Test(arguments: ["image/png", "application/octet-stream", nil])
    func otherContentsAreNotSupported(type: String?) {
        #expect(throws: ImportError.unsupportedFormat) { try imported(resource(Data([1, 2, 3]), type)) }
    }

    @Test func aBrokenFileGivesItsFormatsError() {
        let junk = Data("junk".utf8)
        #expect(throws: ImportError.notAPDF) { try imported(resource(junk, "application/pdf")) }
        #expect(throws: ImportError.notAnEPUB) { try imported(resource(junk, "application/epub+zip")) }
        #expect(throws: ImportError.damaged) {
            try imported(resource(Data("PK junk".utf8), "application/epub+zip"))
        }
    }

    @Test func plainTextIsPartedAtBlankLinesAndNamedByItsFile() throws {
        let data = Data("One line\r\nwrapped here.\r\n\r\n  \r\nSecond.\n".utf8)
        let book = try imported(resource(data, "text/plain", at: "https://a.com/My%20Notes.txt"))
        #expect(book.title == "My Notes")
        #expect(text(book) == ["One line wrapped here.", "Second."])
        #expect(book.chapters.map(\.title) == ["My Notes"])
        #expect(book.toc.map(\.title) == ["My Notes"])
    }

    @Test(arguments: ["text/plain", "text/html"])
    func theServersCharsetIsHonoured(type: String) throws {
        let data = Data("<meta charset=utf-8><p>caf".utf8) + Data([0xE9])
        let book = try imported(resource(data, type, charset: "iso-8859-1"))
        #expect(text(book).first?.hasSuffix("café") == true)
    }

    @Test func aByteOrderMarkComesAheadOfTheServersCharset() {
        #expect(decodeText(Data([0xEF, 0xBB, 0xBF, 0xC3, 0xA9]), charset: "iso-8859-1") == "é")
    }

    @Test(arguments: ["text/plain", "text/html"])
    func aVeryLargeTextFileIsRefused(type: String) {
        let data = Data(repeating: 0x61, count: 20 * 1024 * 1024 + 1)
        #expect(throws: ImportError.tooLarge) { try imported(resource(data, type)) }
    }

    @Test(arguments: ["file:///x", "ftp://example.com/x", "javascript:alert(1)"])
    func onlyWebAddressesAreImported(address: String) async {
        let fetched = resource(html, "text/html")
        #expect(throws: ImportError.invalidURL) {
            try importFetchedResource(fetched, sourceURL: url(address))
        }
        await #expect(throws: ImportError.invalidURL) {
            try await importURL(url(address), fetcher: MockURLFetcher(result: .success(fetched)))
        }
    }

    @Test func aDownloadedBookKeepsTheIDOfTheAddressAskedFor() async throws {
        let fetched = resource(html, "text/html", at: "https://elsewhere.example/final")
        let (book, returned) = try await importURL(source, fetcher: MockURLFetcher(result: .success(fetched)))
        #expect(book.id == webBookID(for: source))
        #expect(book.title == "Page")
        #expect(returned.finalURL == fetched.finalURL)
    }

    @Test func aKeptCopyIsReadWithoutDownloading() async throws {
        let page = try await importPage(source, kept: resource(html, "text/html"), fetcher: offline)
        #expect(text(page.book) == ["Words on a page."])
        #expect(page.book.id == webBookID(for: source))
        #expect(page.downloaded == nil)
    }

    @Test(arguments: [nil, resource(Data([1, 2, 3]), "image/png")])
    func withoutACopyThatCanBeReadThePageIsDownloaded(kept: FetchedResource?) async throws {
        let fetcher = MockURLFetcher(result: .success(resource(html, "text/html")))
        let page = try await importPage(source, kept: kept, fetcher: fetcher)
        #expect(text(page.book) == ["Words on a page."])
        #expect(page.downloaded?.data == html)
    }

    @Test func aDownloadThatCannotBeReadIsNotGivenToBeKept() async {
        let fetcher = MockURLFetcher(result: .success(resource(Data([1, 2, 3]), "image/png")))
        await #expect(throws: ImportError.unsupportedFormat) {
            try await importPage(source, kept: nil, fetcher: fetcher)
        }
    }

    @Test(arguments: [ImportError.httpError(404), .httpError(500), .tooLarge, .fetchFailed])
    func aFailedDownloadKeepsItsError(error: ImportError) async {
        await #expect(throws: error) {
            try await importURL(source, fetcher: MockURLFetcher(result: .failure(error)))
        }
    }
}

/// Answers by the address's path, without the network.
private final class StubProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url!.path
        var headers: [String: String] = [:]
        if path != "/untyped" { headers["Content-Type"] = "text/plain; charset=iso-8859-1" }
        if path == "/declared" { headers["Content-Length"] = "1000" }
        switch path {
        case "/silent":
            return
        case "/offline":
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        default:
            break
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: Int(path.dropFirst()) ?? 200, httpVersion: "HTTP/1.1",
            headerFields: headers)!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let agent = request.value(forHTTPHeaderField: "User-Agent") ?? ""
        client?.urlProtocol(self, didLoad: Data(agent.utf8))
        client?.urlProtocol(self, didLoad: Data(" end".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct SessionURLFetcherTests {
    private func fetch(_ path: String, maxBytes: Int = 1000) async throws -> FetchedResource {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        let fetcher = SessionURLFetcher(configuration: configuration)
        return try await fetcher.fetch(url("https://stub.example" + path), maxBytes: maxBytes)
    }

    @Test func aDownloadGivesItsBytesAndWhatTheServerSaidOfThem() async throws {
        let resource = try await fetch("/page")
        let body = String(decoding: resource.data, as: UTF8.self)
        #expect(body.hasPrefix("Mozilla/5.0"))
        #expect(body.hasSuffix("FocusReader end"))
        #expect(resource.finalURL.path == "/page")
        #expect(resource.mimeType == "text/plain")
        #expect(resource.textEncodingName == "iso-8859-1")
    }

    @Test func aTypeTheServerDidNotGiveIsNotGuessed() async throws {
        #expect(try await fetch("/untyped").mimeType == nil)
    }

    @Test(arguments: [404, 500])
    func aBadStatusIsAnError(status: Int) async {
        await #expect(throws: ImportError.httpError(status)) { try await fetch("/\(status)") }
    }

    @Test(arguments: ["/declared", "/page"])
    func aDownloadPastTheLimitIsStopped(path: String) async {
        await #expect(throws: ImportError.tooLarge) { try await fetch(path, maxBytes: 10) }
    }

    @Test func aNetworkFailureIsAFailedFetch() async {
        await #expect(throws: ImportError.fetchFailed) { try await fetch("/offline") }
    }

    @Test(.timeLimit(.minutes(1))) func aCancelledDownloadThrowsCancellation() async throws {
        let task = Task { try await fetch("/silent") }
        try await Task.sleep(for: .milliseconds(100))
        task.cancel()
        await #expect(throws: CancellationError.self) { try await task.value }
    }

    @Test(.timeLimit(.minutes(1))) func aDownloadCancelledBeforeItStartsThrowsCancellation() async {
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await fetch("/silent")
        }
        await #expect(throws: CancellationError.self) { try await task.value }
    }
}
