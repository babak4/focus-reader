// Draws the app icon into App/Assets.xcassets. Run from anywhere:
//     swift scripts/make-icon.swift
import SwiftUI

func rgb(_ hex: Int, _ opacity: Double = 1) -> Color {
    Color(
        .sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255,
        blue: Double(hex & 255) / 255, opacity: opacity)
}

/// One page of the open book, in the tile's 824 units. The left page mirrors the right one.
struct Page: Shape {
    let left: Bool

    func path(in rect: CGRect) -> Path {
        func point(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: left ? rect.width - x : x, y: y) }
        var path = Path()
        path.move(to: point(412, 262))
        path.addCurve(to: point(712, 232), control1: point(480, 206), control2: point(610, 196))
        path.addLine(to: point(712, 596))
        path.addCurve(to: point(412, 640), control1: point(610, 562), control2: point(480, 580))
        path.closeSubpath()
        return path
    }
}

/// A line of text, from its left end and middle.
func line(_ x: CGFloat, _ y: CGFloat, _ width: CGFloat, _ height: CGFloat, _ color: Color) -> some View {
    RoundedRectangle(cornerRadius: height / 2).fill(color).frame(width: width, height: height)
        .position(x: x + width / 2, y: y)
}

/// A box by its edges, for the small sizes, whose edges must fall on whole pixels.
func box(_ x: ClosedRange<CGFloat>, _ y: ClosedRange<CGFloat>, radius: CGFloat, _ color: Color) -> some View {
    RoundedRectangle(cornerRadius: radius).fill(color)
        .frame(width: x.upperBound - x.lowerBound, height: y.upperBound - y.lowerBound)
        .position(x: (x.lowerBound + x.upperBound) / 2, y: (y.lowerBound + y.upperBound) / 2)
}

let amber = 0xffc21f
let ink = 0x24221e
let leftText = rgb(0x8f897c)
let rightText = rgb(0xb5ae9f)

/// The icon on macOS's grid: an 824 tile in a 1024 canvas. `pixels` picks how much detail it carries.
struct Icon: View {
    let pixels: Int

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 186, style: .continuous)
        ZStack {
            shape.fill(
                LinearGradient(colors: [rgb(0x33353b), rgb(0x17181a)], startPoint: .top, endPoint: .bottom))
            Circle()
                .fill(
                    RadialGradient(
                        colors: [rgb(0xffc83a, 0.34), rgb(0xffc83a, 0)], center: .center, startRadius: 0,
                        endRadius: 400)
                )
                .frame(width: 800, height: 800).position(x: 560, y: 420)
            // Small sizes get a larger book. Its spine stays in the middle, on a pixel edge.
            book.scaleEffect(bookScale, anchor: UnitPoint(x: 0.5, y: 0.51))
            if pixels <= 32 { smallHighlight }
        }
        .frame(width: 824, height: 824)
        .clipShape(shape)
        // Lighter than the tile all round, or the tile is lost on a dark background. Never much under a
        // pixel wide.
        .overlay(
            shape.strokeBorder(
                LinearGradient(
                    colors: [.white.opacity(0.38), .white.opacity(0.18)], startPoint: .top, endPoint: .bottom),
                lineWidth: max(4, 768 / CGFloat(pixels)))
        )
        .compositingGroup()
        .shadow(color: .black.opacity(0.3), radius: 14, y: 12)
        .frame(width: 1024, height: 1024)
    }

    /// Half the book is 300 units, made 320 or 352 so that its sides fall on pixel edges.
    var bookScale: CGFloat { pixels <= 16 ? 320.0 / 300 : pixels <= 32 ? 352.0 / 300 : 1 }

    func across(_ from: Int, _ to: Int) -> LinearGradient {
        LinearGradient(colors: [rgb(from), rgb(to)], startPoint: .leading, endPoint: .trailing)
    }

    var book: some View {
        ZStack {
            Page(left: true).fill(across(0xd8d1c0, 0xb9b2a1))
            Page(left: false).fill(across(0xe9e2d1, 0xfffaf0))
            if pixels > 64 {
                fullText
            } else if pixels > 32 {
                thickText
            }
        }
    }

    @ViewBuilder var fullText: some View {
        line(166, 316, 186, 30, leftText)
        line(166, 400, 186, 30, leftText)
        line(166, 484, 130, 30, leftText)
        line(472, 316, 186, 30, rightText)
        box(450...680, 362...438, radius: 22, rgb(amber))
        line(472, 400, 186, 30, rgb(ink))
        line(472, 484, 130, 30, rightText)
    }

    /// Two thicker lines a page, where three thin ones would blur.
    @ViewBuilder var thickText: some View {
        line(160, 360, 196, 52, leftText)
        line(160, 488, 140, 52, leftText)
        box(444...692, 300...420, radius: 30, rgb(amber))
        line(470, 360, 196, 52, rgb(ink))
        line(470, 488, 140, 52, rightText)
    }

    /// Only the lit word is left. These are tile units: 100 less than the canvas's, whose multiples of 64
    /// are pixel edges at 16 and 32.
    @ViewBuilder var smallHighlight: some View {
        if pixels > 16 {
            box(444...732, 284...508, radius: 40, rgb(amber))
            box(476...700, 364...428, radius: 16, rgb(ink))
        } else {
            // A word here would be two dots.
            box(476...668, 284...476, radius: 32, rgb(amber))
        }
    }
}

@MainActor func writePNG(pixels: Int, to url: URL) throws {
    // Rendered at the final size from the shapes, which is sharper than shrinking one large bitmap.
    let renderer = ImageRenderer(content: Icon(pixels: pixels))
    renderer.scale = CGFloat(pixels) / 1024
    guard let image = renderer.cgImage, image.width == pixels,
        let data = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:])
    else { throw CocoaError(.fileWriteUnknown) }
    try data.write(to: url)
}

@MainActor func writeCatalogue() throws {
    let catalogue = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .appendingPathComponent("App/Assets.xcassets")
    let iconSet = catalogue.appendingPathComponent("AppIcon.appiconset")
    try FileManager.default.createDirectory(at: iconSet, withIntermediateDirectories: true)

    let info = """
          "info" : {
            "author" : "xcode",
            "version" : 1
          }
        """
    var entries: [String] = []
    for points in [16, 32, 128, 256, 512] {
        for scale in [1, 2] {
            let name = "icon_\(points)x\(points)\(scale == 2 ? "@2x" : "").png"
            try writePNG(pixels: points * scale, to: iconSet.appendingPathComponent(name))
            entries.append(
                """
                    {
                      "filename" : "\(name)",
                      "idiom" : "mac",
                      "scale" : "\(scale)x",
                      "size" : "\(points)x\(points)"
                    }
                """)
        }
    }
    try "{\n  \"images\" : [\n\(entries.joined(separator: ",\n"))\n  ],\n\(info)\n}\n"
        .write(to: iconSet.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
    try "{\n\(info)\n}\n"
        .write(to: catalogue.appendingPathComponent("Contents.json"), atomically: true, encoding: .utf8)
}

try MainActor.assumeIsolated { try writeCatalogue() }
