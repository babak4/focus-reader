# PDF & URL Support Implementation Plan

**Goal:** Extend Focus Reader so it can open and read **PDF documents** and **web URLs** (articles, blog posts, and direct links to `.pdf`/`.epub` files) alongside existing EPUB books—using the same focused paragraph reader, word-by-word highlighting, reading aloud (Apple & Kokoro voices), table of contents, and saved reading positions.

**Architecture:** Keep all parsing, extraction, fetching abstractions, and storage logic inside `ReaderCore` so it remains headless and thoroughly unit-tested (`make test`). Both PDFs and web pages produce the existing `Book(id:title:chapters:toc:)` model, so `ReaderSession`, `TimerPacer`, `SpeechPacer`, `ParagraphView`, and `ControlsView` work unchanged. In `App/`, add PDF document registration (`project.yml`), a unified open flow in `AppModel`, an `Open URL…` sheet/command (`⌘L`), drag-and-drop support for PDFs and links, and source-aware recent rows in `LibraryView`.

**Tech Stack:** Swift 6, macOS 26.0, `PDFKit` & `CoreText` (built-in Apple frameworks, no new third-party dependencies), `SwiftSoup` (already in `ReaderCore`), `Foundation.URLSession`, XcodeGen.

---

## Global Constraints

- Follow existing formatting rules: 4-space indentation, 110-character line limit, `make lint` and `make check` must pass.
- Keep `ReaderCore` free of `AppKit`, `SwiftUI`, and `AVFoundation` UI dependencies so `make test` stays fast and headless.
- Never hit the real network in unit tests: abstract HTTP fetching behind a protocol in `ReaderCore` (mirroring `Scheduler` and `SpeechEngine`).
- Preserve full backward compatibility with existing `recents.json` and `settings.json` files on disk.
- Preserve existing EPUB extraction and sentence/word splitting behavior so saved `Position` indexes for EPUB books do not shift.
- Update `project.yml` (never `FocusReader.xcodeproj` or `App/Info.plist` directly) and run `make project` after adding files to `App/`.

---

## Key Design Decisions

### 1. Book Identity & Saved Places
- **EPUB & PDF files:** `book.id` remains the lowercase hex SHA-256 of the file's raw bytes. Moving or renaming a PDF keeps its saved place via the macOS file bookmark, identical to EPUBs.
- **Web URLs:** Dynamic pages often change minor markup (timestamps, ads, CSRF tokens) between fetches, so hashing response bytes would lose the user's place on reload. Instead, normalize the URL (lowercase scheme & host, strip fragment, drop default ports `:80`/`:443`, strip common tracking query parameters like `utm_*`) and derive `book.id = "url-" + sha256(normalizedURL)`.
- **URL Caching:** Save the fetched response (or extracted HTML/data) under `<storage-directory>/cache/<book.id>` when a URL is opened.
  - Reopening a URL from Recents loads from cache immediately—working offline and keeping `Position` indexes exact.
  - Explicitly opening the URL again (via `Open URL…`, drag-and-drop, or a **Reload** context-menu action on the recent item) re-fetches fresh content, updates the cache, and clamps the saved `Position` into the updated text.
  - Removing a recent item via `Storage.remove(bookID:)` deletes its cached file as well.

### 2. Unified Content Dispatch
- **Local files:** Inspect file extension / magic bytes (`%PDF-` vs `PK` ZIP header) and dispatch to `importPDF(at:)` or `importEPUB(at:)`.
- **Remote URLs:** Inspect the HTTP `Content-Type` header (falling back to URL path extension and magic bytes):
  - `application/pdf` → parse with `PDFImporter`
  - `application/epub+zip` → parse with `EPUBImporter`
  - `text/html` / `application/xhtml+xml` → parse with `ArticleExtractor` + `TextExtractor`
  - `text/plain` → split plain text paragraphs directly into a `Book`

### 3. PDF Extraction Strategy
PDFs store positioned glyphs rather than semantic paragraphs. Raw `PDFPage.string` produces hard-wrapped lines, broken hyphenated words, and repeated running headers/footers. `ReaderCore` will use `PDFKit` + `CoreText` (both headless-safe on macOS) to:
1. Extract text runs with font size and bold/italic traits (`CTFontSymbolicTraits`).
2. Strip standalone page numbers and repeated running headers/footers across pages.
3. Re-join hard-wrapped lines into paragraphs, de-hyphenate line-break hyphens, and stitch paragraphs split across page boundaries.
4. Detect headings (via font size relative to document median + outline matches) and build chapters/TOC from `PDFDocument.outlineRoot` (with sensible fallback when a PDF has no outline).

### 4. Web Article Extraction Strategy
Web pages contain navigation, sidebars, footers, cookie banners, and comments. Rather than adding a new dependency, `ReaderCore` will use its existing `SwiftSoup` dependency to implement a Readability-style main-content selector (`ArticleExtractor`), then feed the selected DOM subtree into `TextExtractor`'s existing `ParagraphBuilder` so emphasis, headings, footnotes, image notes, and whitespace handling stay consistent with EPUBs.

---

## Implementation Tasks

### Task 1: Shared Import Infrastructure & Expanded `ImportError` (`ReaderCore`)

**Files:**
- Modify `ReaderCore/Sources/ReaderCore/EPUBImporter.swift`
- Create `ReaderCore/Sources/ReaderCore/DocumentImporter.swift`
- Modify `ReaderCore/Sources/ReaderCore/TextExtractor.swift`
- Modify `ReaderCore/Tests/ReaderCoreTests/EPUBImporterTests.swift`

**Details:**
- [ ] Expand `ImportError` while keeping existing cases intact for source/test compatibility:
  ```swift
  public enum ImportError: Error, Equatable, Sendable {
      case notAnEPUB
      case notAPDF
      case unsupportedFormat
      case damaged
      case copyProtected
      case noReadableText
      case invalidURL
      case fetchFailed
      case httpError(Int)
      case tooLarge
  }
  ```
- [ ] Extract `decodeText(_ data: Data)` and `declaredEncoding(_ data: Data)` from `EPUBImporter.swift` into `DocumentImporter.swift` (internal helper) so both `EPUBImporter` and `WebImporter` share the same BOM / charset / UTF-8 / Latin-1 decoding logic.
- [ ] Add internal `importEPUB(data: Data, fileName: String, id: String? = nil, maxTextSize: Int = maxTotalSize) throws -> Book` overload in `EPUBImporter.swift` so remote `.epub` URLs can reuse the EPUB importer without writing a temporary file.
- [ ] Expose an internal helper in `TextExtractor.swift` so `ArticleExtractor` can call `extractParagraphs(from element: Element)` directly on a pre-selected `SwiftSoup.Element` (in addition to `extractParagraphs(html: String)`), optionally returning heading levels (`h1`–`h6`) for TOC depth.
- [ ] Create `DocumentImporter.swift` with a single local-file entry point:
  ```swift
  public func importDocument(at url: URL) throws -> Book
  ```
  - Checks file header bytes (`%PDF-` → `importPDF(at:)`, `PK` → `importEPUB(at:)`) with extension fallback (`.pdf`, `.epub`), throwing `ImportError.unsupportedFormat` for other file types.
- [ ] Run `make test` and confirm all existing EPUB and `TextExtractor` tests pass unchanged.

---

### Task 2: PDF Importer (`ReaderCore`)

**Files:**
- Create `ReaderCore/Sources/ReaderCore/PDFTextCleanup.swift`
- Create `ReaderCore/Sources/ReaderCore/PDFImporter.swift`
- Create `ReaderCore/Tests/ReaderCoreTests/PDFImporterTests.swift`
- Create `ReaderCore/Tests/ReaderCoreTests/PDFTextCleanupTests.swift`

**Details:**
- [ ] Implement pure, testable text-cleanup heuristics in `PDFTextCleanup.swift`:
  - Data types: `PDFLine(text: String, fontSize: Double, isBold: Bool, isItalic: Bool, isHeadingCandidate: Bool, emphasis: [(NSRange, Emphasis)])` and `PDFPageLines(pageIndex: Int, lines: [PDFLine])`.
  - **Running header/footer detection:** Normalize the first and last non-empty lines of each page (stripping digits and whitespace). If a normalized line repeats on ≥ 3 pages and ≥ 40% of total pages, strip it from every matching page.
  - **Standalone page number stripping:** Remove first/last lines matching standalone Arabic/Roman numerals or `"Page 12"` / `"12 / 40"` / `"— 12 —"` patterns.
  - **Line re-joining & de-hyphenation:**
    - Re-join soft-wrapped lines within a paragraph into single-spaced text while remapping UTF-16 `Emphasis` ranges accurately.
    - Join words broken by a trailing hyphen (`-` or `\u{00AD}`) when the next line begins with a lowercase letter (removing the break hyphen).
    - Start a new paragraph on blank lines, heading transitions, or clear paragraph-end cues (line ends with terminal punctuation and is significantly shorter than the typical line length, or next line starts with a list bullet/marker).
  - **Cross-page paragraph stitching:** If the final paragraph on page *N* is `.text`, does not end in terminal punctuation (`.`, `!`, `?`, `:`, closing quote/paren), and the first paragraph on page *N+1* is `.text` starting with a lowercase letter, merge them into a single paragraph.
  - **Heading detection:** Compute median body font size across the document. Mark short standalone lines with `fontSize >= median * 1.25` (or matching a `PDFOutline` destination) as `Paragraph(kind: .heading, ...)`.
- [ ] Implement `PDFImporter.swift` using `PDFKit` and `CoreText`:
  - Public entry points:
    ```swift
    public func importPDF(at url: URL) throws -> Book
    func importPDF(data: Data, fileName: String, id: String? = nil, maxFileSize: Int = maxPDFSize) throws -> Book
    ```
  - Enforce `maxPDFSize` (200 MB default, overridable in tests), throwing `ImportError.tooLarge`.
  - Verify `%PDF-` header (within the first 1024 bytes, per PDF spec) before handing to `PDFDocument(data:)`; throw `ImportError.notAPDF` if header is missing, `ImportError.damaged` if `PDFDocument` fails to initialize.
  - Check `document.isLocked` → throw `ImportError.copyProtected`.
  - Read title from `document.documentAttributes?[PDFDocumentAttribute.titleAttribute]`, falling back to `fileName`.
  - Iterate pages (`0..<document.pageCount`): extract `page.attributedString` (falling back to `page.string`), inspect `CTFont` size and `CTFontGetSymbolicTraits` (`.boldTrait`, `.italicTrait`) to build `PDFPageLines`.
  - Run `PDFTextCleanup` to produce paragraphs plus a `pageToParagraph: [Int: Int]` map.
  - Guard at least one paragraph has words; otherwise throw `ImportError.noReadableText` (covers scanned image-only PDFs).
  - **Outline & Chapters:**
    - Walk `document.outlineRoot` recursively (capped at `maxContentsDepth = 64`). Resolve each item's `destination?.page` (or `PDFActionGoTo.destination.page`) to its page index and corresponding paragraph index.
    - Divide paragraphs into `Chapter`s at outline boundaries (reusing the same chapter-start grouping logic as `EPUBImporter`) and generate nested `TOCEntry` items.
    - Fallback when the PDF has no usable outline:
      - If `.heading` paragraphs were detected, create one chapter per top-level heading (or one chapter with headings as `TOCEntry` items).
      - If no headings exist, create a single chapter titled with the document title (and a single `TOCEntry` at `0,0,0`).
  - Compute `id = id ?? sha256(data)`.
- [ ] Add unit tests in `PDFTextCleanupTests.swift` and `PDFImporterTests.swift`:
  - Generate synthetic PDFs programmatically in tests using `CoreGraphics` (`CGContext` PDF consumer) + `PDFKit` (multi-page, bold/italic, headings, outlines, empty/image-only PDF, encrypted/locked PDF via `CGPDFContext` password options).
  - Test header/footer removal, page number stripping, hyphenation joining, cross-page paragraph merging, outline-to-chapter division, no-outline fallback, invalid/corrupt files, password-protected PDFs, and scanned/empty PDFs.
- [ ] Run `make test` and confirm all tests pass.

---

### Task 3: Web Fetcher & HTML Article Extractor (`ReaderCore`)

**Files:**
- Create `ReaderCore/Sources/ReaderCore/ArticleExtractor.swift`
- Create `ReaderCore/Sources/ReaderCore/WebImporter.swift`
- Create `ReaderCore/Tests/ReaderCoreTests/ArticleExtractorTests.swift`
- Create `ReaderCore/Tests/ReaderCoreTests/WebImporterTests.swift`

**Details:**
- [ ] Implement `ArticleExtractor.swift` using `SwiftSoup`:
  - `func extractArticle(html: String, url: URL) throws -> (title: String, paragraphs: [Paragraph], headings: [(index: Int, title: String, level: Int)])`
  - **Title extraction** (priority order):
    1. `<meta property="og:title">` or `<meta name="twitter:title">`
    2. First `<h1>` inside `<article>` or `<main>`
    3. `<title>` (trimming common trailing `" | Site"` / `" - Site"` / `" — Site"` suffixes when a clear separator exists and the left side is non-empty)
    4. Fallback: URL host + last path component
  - **Boilerplate stripping:** Remove `nav`, `footer`, `aside`, `form`, `button`, `input`, `select`, `textarea`, `iframe`, `noscript`, `dialog`, `menu`, `[role="navigation"]`, `[role="banner"]`, `[role="contentinfo"]`, `[role="complementary"]`, `[aria-hidden="true"]`, page-level `<header>` (outside `<article>`), and elements whose `class`/`id` matches common noise patterns (e.g. `sidebar`, `comments`, `share`, `social`, `cookie`, `newsletter`, `subscribe`, `related`, `breadcrumb`, `promo`, `advert`) while avoiding stripping `body`/`main`/`article`.
  - **Main content selection:**
    - Prefer `<article>`, `<main>`, or `[role="main"]` if present and containing ≥ 200 characters of non-link paragraph text.
    - Otherwise score candidate blocks (`div`, `section`, `article`, `main`) by paragraph text length, comma/sentence count, semantic class/id bonuses, and link-density penalty (`linkChars / totalChars`).
    - Fall back to `<body>` if no candidate scores above threshold.
  - **Paragraph & Chapter building:**
    - Run `TextExtractor`'s `extractParagraphs(from:)` on the selected container.
    - Avoid duplicating the article title if the first paragraph is an `<h1>` identical to the extracted title.
    - Build `Chapter`s and `TOCEntry` items from detected headings (`h1`–`h6`):
      - If there are ≥ 2 top-level section headings, split into chapters at those headings (keeping any lead-in text before the first heading in an opening chapter titled with the article title) and nest subheadings in `toc`.
      - Otherwise keep a single chapter titled with the article title (or `"Article"` if redundant) and list any headings in `toc`.
    - Throw `ImportError.noReadableText` if no paragraph contains words.
- [ ] Implement `WebImporter.swift`:
  - Define URL normalization & validation helper:
    ```swift
    public func normalizeWebURL(_ input: String) -> URL?
    ```
    - Trims whitespace; prepends `"https://"` if no scheme is present and input looks like a domain/host.
    - Accepts only `http` and `https` schemes with a non-empty host.
    - Canonicalizes for ID hashing (lowercase scheme & host, strips `#fragment`, removes default ports, strips `utm_*`, `fbclid`, `gclid` query params).
  - Define testable fetching protocol & default `URLSession` implementation:
    ```swift
    public struct FetchedResource: Sendable {
        public let data: Data
        public let finalURL: URL
        public let mimeType: String?
        public let textEncodingName: String?
    }

    public protocol URLFetcher: Sendable {
        func fetch(_ url: URL, maxBytes: Int) async throws -> FetchedResource
    }

    public struct SessionURLFetcher: URLFetcher { ... }
    ```
    - `SessionURLFetcher` enforces a 20-second timeout, sets a clean `User-Agent`, checks HTTP status (`200..<300`, else `ImportError.httpError(statusCode)`), checks `expectedContentLength` and streamed byte count against `maxBytes` (`ImportError.tooLarge`), and maps network failures to `ImportError.fetchFailed`.
  - Public entry points:
    ```swift
    public func importURL(
        _ url: URL,
        fetcher: any URLFetcher = SessionURLFetcher()
    ) async throws -> (book: Book, resource: FetchedResource)

    public func importFetchedResource(_ resource: FetchedResource, sourceURL: URL) throws -> Book
    ```
    - `importFetchedResource` dispatches by `mimeType` / extension / magic bytes:
      - PDF → `importPDF(data:..., id: canonicalID)`
      - EPUB → `importEPUB(data:..., id: canonicalID)`
      - HTML/XHTML → `decodeText` (honoring `textEncodingName` first) → `extractArticle`
      - `text/plain` → split on blank lines into `Paragraph`s, single chapter
      - Otherwise → `ImportError.unsupportedFormat`
- [ ] Add thorough unit tests in `ArticleExtractorTests.swift` and `WebImporterTests.swift` using a `MockURLFetcher`:
  - Standard blog/news article with `<nav>`, `<aside>`, `<footer>`, comments, and `<article>`.
  - Fallback scoring when `<article>` is absent.
  - Heading-based chapters & TOC depth.
  - Direct PDF URL (`application/pdf`), direct EPUB URL (`application/epub+zip`), and plain text URL (`text/plain`).
  - HTTP 404/500 errors, oversized responses, invalid schemes (`ftp://`, `javascript:`), bare domain normalization (`example.com/post` → `https://example.com/post`), canonical ID stability across fragments/UTM params, and empty/JS-only pages (`noReadableText`).
- [ ] Run `make test` and confirm all tests pass.

---

### Task 4: Multi-Source `RecentBook`, URL Caching & Backward-Compatible `Storage` (`ReaderCore`)

**Files:**
- Modify `ReaderCore/Sources/ReaderCore/Storage.swift`
- Modify `ReaderCore/Tests/ReaderCoreTests/StorageTests.swift`

**Details:**
- [ ] Extend `RecentBook` cleanly without breaking existing `recents.json` decoding:
  - Add `public var webURL: URL?` (decoded optionally via `values.read(.webURL, into: &webURL)`, defaulting to `nil` for legacy entries).
  - Add convenience computed property:
    ```swift
    public var isWeb: Bool { webURL != nil }
    ```
  - Existing `fileURL: URL?` continues returning `nil` when `bookmark` is empty (which is true for web items), and `isWeb` distinguishes web items from missing local files.
- [ ] Update `Storage.opened(_ book: Book, at url: URL) throws -> Position`:
  - If `url.isFileURL`: create `bookmarkData()` as before, `webURL = nil`.
  - If `!url.isFileURL` (`http`/`https`): `bookmark = Data()`, `webURL = url`.
- [ ] Add lightweight URL resource caching in `Storage`:
  - Store cached payloads in `directory.appending(path: "cache")` as `<book.id>.cache` (JSON wrapper storing `finalURL`, `mimeType`, `textEncodingName`, plus raw `data` or separate `.data` + `.meta.json`).
  - Add methods:
    ```swift
    public func cacheResource(_ resource: FetchedResource, for bookID: String)
    public func cachedResource(for bookID: String) -> FetchedResource?
    ```
  - Update `Storage.remove(bookID:)` to also delete any cached files for `bookID` (ignoring missing-file errors).
- [ ] Add unit tests in `StorageTests.swift`:
  - Opening a web URL saves `webURL`, preserves `place` and `progress` across reload, and has `isWeb == true`.
  - Legacy `recents.json` entries without `webURL` decode cleanly with `webURL == nil`.
  - Caching a `FetchedResource`, reading it back, and confirming `remove(bookID:)` deletes the cache file.
- [ ] Run `make test` and confirm all tests pass.

---

### Task 5: App Layer — File Associations, Unified Opening & URL UI (`App` & `project.yml`)

**Files:**
- Modify `project.yml`
- Modify `App/AppModel.swift`
- Modify `App/FocusReaderApp.swift`
- Modify `App/LibraryView.swift`
- Create `App/OpenURLSheet.swift`

**Details:**
- [ ] Update `project.yml` `CFBundleDocumentTypes` to register PDF documents alongside EPUBs:
  ```yaml
  CFBundleDocumentTypes:
    - CFBundleTypeName: EPUB book
      CFBundleTypeRole: Viewer
      LSHandlerRank: Alternate
      LSItemContentTypes: [org.idpf.epub-container]
    - CFBundleTypeName: PDF document
      CFBundleTypeRole: Viewer
      LSHandlerRank: Alternate
      LSItemContentTypes: [com.adobe.pdf]
  ```
- [ ] Update `App/AppModel.swift`:
  - Add `var showOpenURL = false` (to drive the `Open URL…` sheet from menu shortcut or button).
  - Track the active open `Task` (or use `request` generation counter + task cancellation) so opening a new file/URL cancels an in-flight network fetch immediately.
  - Update `open(_ url: URL, expecting id: String? = nil, forceReload: Bool = false)`:
    - If `url.isFileURL`: run `importDocument(at: url)` off the main actor.
    - If `url.scheme == "http" || url.scheme == "https"`:
      - Check `storage.cachedResource(for:)` when `!forceReload` and `expecting != nil` (opening from Recents); if cached, parse locally via `importFetchedResource` off the main actor.
      - Otherwise run `importURL(url)` off the main actor, cache the returned `FetchedResource` in `storage`, and call `show(book, from: url)`.
  - Add `openURLString(_ raw: String)`:
    - Uses `normalizeWebURL(raw)`. If invalid, sets `notice = Notice(message: "Enter a valid web address (http or https).")`; otherwise closes the sheet and calls `open(url, forceReload: true)`.
  - Update `chooseFile(for recent: RecentBook? = nil)`:
    - `panel.allowedContentTypes = [.epub, .pdf]` (imported from `UniformTypeIdentifiers`).
  - Update `open(_ recent: RecentBook)`:
    - If `let url = recent.webURL`: call `open(url, expecting: recent.id, forceReload: false)`.
    - Else if `let url = recent.fileURL`: call `open(url, expecting: recent.id)`.
    - Else: `missing.insert(recent.id)`.
  - Add `reload(_ recent: RecentBook)`:
    - If `let url = recent.webURL`: call `open(url, expecting: recent.id, forceReload: true)`.
  - Update `findMissing()`:
    - Exclude web recents: `storage.recents.filter { !$0.isWeb && $0.fileURL == nil }.map(\.id)`.
  - Update `message(for error: Error)` for all new `ImportError` cases with clear, concise user copy:
    - `.notAnEPUB` → `"This file isn't an EPUB book."`
    - `.notAPDF` → `"This file isn't a PDF document."`
    - `.unsupportedFormat` → `"This file type isn't supported. Open an EPUB, PDF, or web page."`
    - `.damaged` → `"This document is damaged and can't be opened."`
    - `.copyProtected` → `"This document is password-protected or DRM-locked, so it can't be opened here."`
    - `.noReadableText` → `"This document has no text to read. It may contain only images or require JavaScript."`
    - `.invalidURL` → `"That doesn't look like a valid web address."`
    - `.fetchFailed` → `"Couldn't load that web page. Check your connection and try again."`
    - `.httpError(let code)` → `"The web page couldn't be loaded (HTTP \(code))."`
    - `.tooLarge` → `"This document is too large to open."`
- [ ] Create `App/OpenURLSheet.swift`:
  - Compact, keyboard-friendly sheet matching Focus Reader's palette (`Palette`):
    - TextField focused on appear (`@FocusState`), placeholder `"https://example.com/article"`, pre-filling clipboard contents automatically if the pasteboard currently holds a valid `http`/`https` URL.
    - Submit on Return (`Open`), dismiss on Escape (`Cancel`).
    - Inline validation hint if the entered text is not a valid URL.
  - Pauses playback (`current?.session.pause()`) when opened while reading a book, matching `chooseFile()`.
- [ ] Update `App/FocusReaderApp.swift`:
  - In `FileCommands`: add `Button("Open URL…") { model.presentOpenURL() }.keyboardShortcut("l")` next to `Open…` (`⌘O`).
  - In `AppDelegate.application(_:open:)`: accept both file URLs and `http`/`https` URLs.
  - In `RootView`:
    - Attach `.sheet(isPresented: $model.showOpenURL) { OpenURLSheet(model: model, palette: style.palette) }`.
    - Update `.dropDestination(for: URL.self)` to accept both file URLs and `http`/`https` URLs (so dragging a link from Safari/Chrome opens it).
- [ ] Update `App/LibraryView.swift`:
  - Place `Open…` (primary) and `Open URL…` (secondary) side by side in an `HStack(spacing: 8)`.
  - Update subtitle text to `"or drag an EPUB, PDF, or link here"`.
  - In `row(_ recent:)`:
    - For web items (`recent.webURL`), show the host (e.g. `example.com`) in soft 11 pt text beneath the title, matching the visual style of `"File not found"`.
    - Context menu for web items: `"Reload"` (`model.reload(recent)`), `"Open in Browser"` (`NSWorkspace.shared.open(url)`), `"Remove from List"`.
- [ ] Run `make project && make debug` and verify the Debug build compiles cleanly with no warnings.

---

### Task 6: Debug CLI & Documentation (`App`, `README.md`, `CLAUDE.md`)

**Files:**
- Modify `App/DebugSnapshot.swift`
- Modify `README.md`
- Modify `CLAUDE.md`

**Details:**
- [ ] Update `App/DebugSnapshot.swift`:
  - In `-open <target>`: if `<target>` starts with `http://` or `https://`, pass `URL(string: target)` to `model.open(...)` instead of `URL(filePath: target)`. Local `.pdf` paths work automatically via `importDocument(at:)`.
  - Optionally add a sample web URL entry in `-recents` so `LibraryView` snapshots exercise both file and web rows.
- [ ] Update `README.md`:
  - Update intro and feature list: EPUB 2/3, PDF (text-based), and web URLs (articles & direct PDF/EPUB links).
  - Add `⌘L` (`Open URL…`) to the keyboard shortcut table.
  - Note limitations clearly: scanned image-only PDFs (no OCR), password-protected PDFs, and pages that require JavaScript or login/paywalls.
- [ ] Update `CLAUDE.md`:
  - Update the Architecture summary (Flow, Book model, Storage) to mention `DocumentImporter`, `PDFImporter`, `WebImporter`, `ArticleExtractor`, and cached web recents.

---

### Task 7: Verification & QA

- [ ] **Lint & Unit Tests:**
  ```sh
  make check
  ```
  Confirm `make lint`, `make test`, and `make debug` all pass with zero failures.
- [ ] **Release Build:**
  ```sh
  make build
  ```
- [ ] **Automated UI Snapshots (Debug binary):**
  - Open screen with mixed EPUB, PDF, and URL recents (`-recents -snapshot ...`).
  - Open a real local PDF via `-open /path/to/sample.pdf -snapshot ...` and verify paragraph display, title pill, and contents list.
  - Verify light and dark themes (`-light`, `-dark`).
- [ ] **Manual End-to-End Matrix:**
  - **PDF — text book with outline:** Open via `⌘O`, Finder *Open With*, and drag-and-drop. Verify chapters/TOC match the PDF outline, headers/footers/page numbers are stripped, hyphenated words rejoin cleanly, and Kokoro + Apple voices read aloud with word highlighting.
  - **PDF — multi-column academic paper:** Verify column reading order, headings, and progress persistence across relaunch.
  - **PDF — edge cases:** Password-protected PDF shows clear error; scanned image-only PDF shows `"no text to read"` notice; corrupt file shows `"damaged"` notice.
  - **URL — web article:** Open via `⌘L` (with and without `https://`), pasteboard pre-fill, and dragging a link from Safari. Verify navigation/ads/sidebars are stripped, title & headings populate the top bar and Contents popover, and reading aloud works smoothly.
  - **URL — direct PDF & EPUB links:** Open a direct `https://.../paper.pdf` and `https://.../book.epub` URL and confirm they open via the respective importers.
  - **URL — offline reopen & reload:** Disconnect network, reopen the recent URL from the Library screen (loads from cache at saved sentence); reconnect and use context menu → **Reload** to refresh.
  - **URL — removal:** Remove a web recent and confirm its cache file is deleted from `~/Library/Application Support/FocusReader/cache/`.
  - **Backward compatibility:** Launch with an existing `recents.json` from before this change; confirm all existing EPUB recents and saved places load untouched.

---

## Known Limitations & Future Follow-ups

- **Scanned (image-only) PDFs:** Out of scope for v1; they report `ImportError.noReadableText`. A future enhancement could offer optional on-device OCR via Apple's `Vision` framework (`VNRecognizeTextRequest`).
- **JavaScript-rendered / SPAs & Paywalled Pages:** `URLSession` fetches raw HTML without executing JavaScript or sharing browser cookies. Sites that render all content client-side may return `noReadableText`. A future enhancement could add an optional `WKWebView` headless fallback for empty HTML responses.
- **Custom URL Scheme / Share Extension:** A future enhancement could register a `focusreader://open?url=...` scheme or macOS Share Extension to send pages directly from Safari.
