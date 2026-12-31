// The opening screen, and the messages about opening books.
import ReaderCore
import SwiftUI

struct LibraryView: View {
    let model: AppModel
    let palette: Palette

    var body: some View {
        ZStack {
            Color(nsColor: palette.background).ignoresSafeArea()
            VStack(spacing: 10) {
                Text("Focus Reader").font(.system(size: 22, weight: .semibold))
                HStack(spacing: 8) {
                    Button("Open…") { model.chooseFile() }
                        .buttonStyle(ReaderButtonStyle(palette: palette, isMain: true))
                    Button("Open URL…") { model.presentOpenURL() }
                        .buttonStyle(ReaderButtonStyle(palette: palette))
                }
                Text("or drag an EPUB, PDF, or link here")
                    .font(.system(size: 12))
                    .foregroundStyle(Color(nsColor: palette.soft))
                recents
            }
            .frame(maxWidth: 480)
            .padding(.horizontal, 20)
            .padding(.vertical, 16)
        }
        .foregroundStyle(Color(nsColor: palette.text))
    }

    private var recents: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(model.storage.recents) { recent in
                    Divider().overlay(Color(nsColor: palette.line))
                    row(recent)
                }
            }
        }
        .padding(.top, 8)
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private func row(_ recent: RecentBook) -> some View {
        let isMissing = model.missing.contains(recent.id)
        let percent = recent.progress.formatted(
            .percent.precision(.fractionLength(0)).rounded(rule: .down))
        return HStack(spacing: 10) {
            Button {
                model.open(recent)
            } label: {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(recent.title).lineLimit(1)
                        if let note = isMissing ? "File not found" : recent.webURL?.host() {
                            Text(note)
                                .font(.system(size: 11))
                                .foregroundStyle(Color(nsColor: palette.soft))
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 12)
                    Text(percent)
                        .monospacedDigit()
                        .foregroundStyle(Color(nsColor: palette.soft))
                        .accessibilityLabel("\(percent) read")
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if isMissing {
                Button("Locate…") { model.chooseFile(for: recent) }
                    .buttonStyle(ReaderButtonStyle(palette: palette))
                Button("Remove") { model.remove(recent) }
                    .buttonStyle(ReaderButtonStyle(palette: palette))
            } else {
                Button {
                    model.remove(recent)
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 10))
                        .foregroundStyle(Color(nsColor: palette.soft))
                        .frame(width: 20, height: 20)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("Remove from this list")
                .accessibilityLabel("Remove \(recent.title) from the list")
            }
        }
        .font(.system(size: 13))
        .frame(minHeight: 44)
        .contextMenu {
            if let url = recent.webURL {
                Button("Reload") { model.reload(recent) }
                Button("Open in Browser") { NSWorkspace.shared.open(url) }
            }
            if isMissing {
                Button("Locate…") { model.chooseFile(for: recent) }
            }
            Button("Remove from List") { model.remove(recent) }
        }
    }
}

/// "Opening…" while a book is read, or what went wrong with it.
struct NoticeBanner: View {
    let model: AppModel
    let palette: Palette

    var body: some View {
        if model.isOpening {
            banner {
                ProgressView().controlSize(.small)
                Text("Opening…")
            }
        } else if let notice = model.notice {
            banner {
                Text(notice.message).fixedSize(horizontal: false, vertical: true)
                if let other = notice.other {
                    Button("Open as New Book") { model.show(other.book, from: other.url) }
                        .buttonStyle(ReaderButtonStyle(palette: palette))
                }
                Button(notice.other == nil ? "OK" : "Cancel") { model.notice = nil }
                    .buttonStyle(ReaderButtonStyle(palette: palette))
            }
        }
    }

    private func banner(@ViewBuilder content: () -> some View) -> some View {
        let shape = RoundedRectangle(cornerRadius: 10)
        return HStack(spacing: 10, content: content)
            .font(.system(size: 13))
            .foregroundStyle(Color(nsColor: palette.text))
            .padding(.vertical, 8)
            .padding(.horizontal, 14)
            // The shadow is the box's alone, or the words would cast their own.
            .background(
                shape.fill(Color(nsColor: palette.panel))
                    .shadow(color: .black.opacity(0.2), radius: 8, y: 3)
            )
            .overlay(shape.strokeBorder(Color(nsColor: palette.line)))
            .padding(.horizontal, 20)
    }
}
