// Draws small PDFs for the importer's tests.
import CoreGraphics
import CoreText
import Foundation
import PDFKit

/// A line of text at a place on the page, `y` measured down from the top.
struct DrawnLine {
    var text: String
    var x = 72.0
    var y: Double
    var size = 12.0
    var font = "Times-Roman"
    /// Read from the foot of the page to its head, starting at `x` and `y`.
    var isSideways = false

    init(
        _ text: String, x: Double = 72, y: Double, size: Double = 12, font: String = "Times-Roman",
        isSideways: Bool = false
    ) {
        (self.text, self.x, self.y, self.size, self.font) = (text, x, y, size, font)
        self.isSideways = isSideways
    }
}

/// Lines of body text one under another.
func drawnLines(_ texts: [String], x: Double = 72, from y: Double = 100) -> [DrawnLine] {
    texts.enumerated().map { DrawnLine($1, x: x, y: y + Double($0) * 14) }
}

/// An outline entry leading to a page, or nowhere.
struct DrawnEntry {
    var title: String
    var page: Int?
    var children: [DrawnEntry] = []

    init(_ title: String, page: Int?, _ children: [DrawnEntry] = []) {
        (self.title, self.page, self.children) = (title, page, children)
    }
}

struct PDFFixture {
    var pages: [[DrawnLine]]
    var outline: [DrawnEntry] = []
    var title: String?
    var password: String?

    func data() -> Data {
        let data = NSMutableData()
        var box = CGRect(x: 0, y: 0, width: 612, height: 792)
        var info: [CFString: Any] = [:]
        if let title { info[kCGPDFContextTitle] = title }
        if let password {
            info[kCGPDFContextUserPassword] = password
            info[kCGPDFContextOwnerPassword] = password
        }
        let context = CGContext(
            consumer: CGDataConsumer(data: data)!, mediaBox: &box, info as CFDictionary)!
        for lines in pages {
            context.beginPDFPage(nil)
            // A page with no text still has something on it, as a scanned one does.
            if lines.isEmpty { context.fill(CGRect(x: 100, y: 100, width: 200, height: 200)) }
            for line in lines {
                let font = CTFontCreateWithName(line.font as CFString, line.size, nil)
                let string = NSAttributedString(
                    string: line.text,
                    attributes: [NSAttributedString.Key(kCTFontAttributeName as String): font])
                context.saveGState()
                context.translateBy(x: line.x, y: 792 - line.y)
                if line.isSideways { context.rotate(by: .pi / 2) }
                context.textPosition = .zero
                CTLineDraw(CTLineCreateWithAttributedString(string), context)
                context.restoreGState()
            }
            context.endPDFPage()
        }
        context.closePDF()
        return outline.isEmpty ? data as Data : adding(outline, to: data as Data)
    }

    private func adding(_ entries: [DrawnEntry], to data: Data) -> Data {
        let document = PDFDocument(data: data)!
        func add(_ entries: [DrawnEntry], to parent: PDFOutline) {
            for entry in entries {
                let item = PDFOutline()
                item.label = entry.title
                if let page = entry.page.flatMap(document.page(at:)) {
                    item.destination = PDFDestination(page: page, at: CGPoint(x: 0, y: 792))
                }
                parent.insertChild(item, at: parent.numberOfChildren)
                add(entry.children, to: item)
            }
        }
        let root = PDFOutline()
        add(entries, to: root)
        document.outlineRoot = root
        return document.dataRepresentation()!
    }
}

/// A one-page PDF written out by hand, for structures that PDFKit will not produce. The objects
/// from 5 on are `extra`, and `catalog` adds to the document's catalogue.
func handmadePDF(catalog: String, extra: [String]) -> Data {
    let content = "BT /F1 12 Tf 72 700 Td (Some words to read.) Tj ET"
    let objects =
        [
            "<< /Type /Catalog /Pages 2 0 R \(catalog) >>",
            "<< /Type /Pages /Kids [3 0 R] /Count 1 >>",
            "<< /Type /Page /Parent 2 0 R /MediaBox [0 0 612 792] /Contents 4 0 R /Resources "
                + "<< /Font << /F1 << /Type /Font /Subtype /Type1 /BaseFont /Helvetica >> >> >> >>",
            "<< /Length \(content.utf8.count) >>\nstream\n\(content)\nendstream",
        ] + extra
    var file = "%PDF-1.7\n"
    var offsets: [Int] = []
    for (index, object) in objects.enumerated() {
        offsets.append(file.utf8.count)
        file += "\(index + 1) 0 obj\n\(object)\nendobj\n"
    }
    let table = file.utf8.count
    file += "xref\n0 \(objects.count + 1)\n0000000000 65535 f \n"
    for offset in offsets {
        file += String(format: "%010d 00000 n \n", offset)
    }
    file += "trailer\n<< /Size \(objects.count + 1) /Root 1 0 R >>\nstartxref\n\(table)\n%%EOF\n"
    return Data(file.utf8)
}
