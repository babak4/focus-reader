// The bar over the text: the book and chapter, then the voice, theme, settings and books.
import ReaderCore
import SwiftUI

/// How tall the bar is. The panels that open from it are placed by this.
let topBarHeight: CGFloat = 44
private let voiceNameWidth: CGFloat = 130

struct TopBar: View {
    let model: AppModel
    let book: Book
    let session: ReaderSession
    let style: ReadingStyle
    /// The buttons are faded out, and the title and chapter stay.
    let hidden: Bool
    /// The window is narrow, and Books is only its icon.
    let narrow: Bool
    @Binding var contentsOpen: Bool

    var body: some View {
        let palette = style.palette
        HStack(spacing: 8) {
            title
            ChapterButton(book: book, session: session, palette: palette, isOpen: $contentsOpen)
                .layoutPriority(1)
            Spacer(minLength: 4)
            Group {
                voiceMenu
                themeSwitch
                panelButton(.reading, "Reading options") {
                    Image(systemName: "arrow.up.and.down.text.horizontal")
                }
                panelButton(.type, "Font and size") {
                    Text("Aa")
                }
                booksButton
            }
            .fixedSize()
            .fading(hidden)
        }
        .padding(.horizontal, 20)
        .frame(height: topBarHeight)
    }

    /// In inverse colours, with a glow around it.
    private var title: some View {
        let text = Color(nsColor: style.palette.text)
        return Text(book.title)
            .font(.system(size: 13, weight: .semibold))
            .lineLimit(1)
            .frame(minWidth: 60)
            .foregroundStyle(Color(nsColor: style.palette.background))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            // The shadows are the capsule's alone, or the letters would glow too.
            .background(
                Capsule().fill(text)
                    .shadow(color: text, radius: 3)
                    .shadow(color: text, radius: 8)
            )
            .overlay(
                Capsule().strokeBorder(Color(nsColor: style.palette.soft))
            )
            .help(book.title)
    }

    /// None, then every voice; the choice turns audio on or off with it.
    private var voiceMenu: some View {
        let voices = model.voices
        let chosen = model.isAloud ? model.voiceID : nil
        let name = voices.first { $0.id == chosen }?.name ?? "None"
        return Menu {
            Picker(
                "Voice",
                selection: Binding(
                    get: { chosen }, set: { model.storage.settings.chooseVoice($0) })
            ) {
                Text("None").tag(String?.none)
                ForEach(voices) { Text($0.name).tag(Optional($0.id)) }
            }
            .pickerStyle(.inline)
            .labelsHidden()
            Divider()
            Button(voiceHint) {}.disabled(true)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: chosen == nil ? "speaker.slash.fill" : "speaker.wave.2.fill")
                Text(name)
                    .lineLimit(1)
                    .frame(maxWidth: voiceNameWidth)
                triangle
            }
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(ReaderButtonStyle(palette: style.palette))
        .help("Voice")
        .accessibilityLabel("Voice")
        .accessibilityValue(name)
    }

    /// Where to get more voices than those listed.
    private var voiceHint: String {
        model.voices.contains { $0.id.hasPrefix(kokoroVoicePrefix) }
            ? "More voices can be downloaded in System Settings or added via Kokoro."
            : "Better voices can be downloaded in System Settings."
    }

    private var themeSwitch: some View {
        Toggle(
            "Dark theme",
            isOn: Binding(get: { style.dark }, set: { model.storage.settings.dark = $0 })
        )
        .toggleStyle(ThemeSwitchStyle(palette: style.palette))
        .help("Dark theme")
    }

    private func panelButton(
        _ panel: Panel, _ name: String, @ViewBuilder label: () -> some View
    ) -> some View {
        let isOpen = model.panel == panel
        return Button {
            model.toggle(panel)
        } label: {
            label().frame(minWidth: 18)
        }
        .buttonStyle(ReaderButtonStyle(palette: style.palette, isOn: isOpen))
        .help(name)
        .accessibilityLabel(name)
        .accessibilityAddTraits(isOpen ? .isSelected : [])
    }

    private var booksButton: some View {
        Button(action: model.closeBook) {
            HStack(spacing: 5) {
                Image(systemName: "books.vertical.fill")
                if !narrow { Text("Books") }
            }
        }
        .buttonStyle(ReaderButtonStyle(palette: style.palette))
        .help("Back to the books")
        .accessibilityLabel("Back to the books")
    }
}

/// Says that a menu or list opens from here.
private var triangle: some View {
    Image(systemName: "arrowtriangle.down.fill")
        .font(.system(size: 7))
        .accessibilityHidden(true)
}

/// A track with a knob that slides from the sun, for light, to the moon, for dark.
private struct ThemeSwitchStyle: ToggleStyle {
    let palette: Palette

    func makeBody(configuration: Configuration) -> some View {
        let isOn = configuration.isOn
        Button {
            configuration.isOn.toggle()
        } label: {
            Capsule()
                .fill(Color(nsColor: palette.dim))
                .frame(width: 46, height: 24)
                .overlay(alignment: isOn ? .trailing : .leading) {
                    Circle()
                        .fill(Color(nsColor: palette.background))
                        .shadow(color: .black.opacity(0.3), radius: 1.5, y: 1)
                        .overlay {
                            Image(systemName: isOn ? "moon.fill" : "sun.max.fill")
                                .font(.system(size: 11))
                                .foregroundStyle(Color(nsColor: palette.text))
                        }
                        .padding(2)
                }
                .contentShape(Capsule())
                .animation(.easeInOut(duration: 0.15), value: isOn)
        }
        .buttonStyle(.plain)
        .accessibilityRepresentation {
            Toggle(isOn: configuration.$isOn) { configuration.label }
        }
    }
}

/// The chapter's name, which opens the contents list.
private struct ChapterButton: View {
    let book: Book
    let session: ReaderSession
    let palette: Palette
    @Binding var isOpen: Bool

    var body: some View {
        let title = session.chapter.title
        Button {
            isOpen = true
        } label: {
            HStack(spacing: 6) {
                Text(title).lineLimit(1)
                triangle
            }
        }
        .buttonStyle(ReaderButtonStyle(palette: palette, isOn: isOpen))
        .help("Contents")
        .accessibilityLabel("Contents")
        .accessibilityValue(title)
        .popover(isPresented: $isOpen, arrowEdge: .bottom) {
            ContentsList(
                entries: book.toc,
                current: book.tocIndex(at: session.position)
            ) { entry in
                session.jump(to: entry.position)
                isOpen = false
            }
        }
    }
}

private struct ContentsList: View {
    let entries: [TOCEntry]
    /// The entry being read.
    let current: Int?
    let pick: (TOCEntry) -> Void

    private let rowHeight: CGFloat = 26

    var body: some View {
        ScrollViewReader { scroller in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(entries.indices, id: \.self) { index in
                        row(index)
                    }
                }
                .padding(8)
            }
            .onAppear { scroller.scrollTo(current, anchor: .center) }
        }
        .frame(width: 300, height: min(360, CGFloat(entries.count) * rowHeight + 16))
        // Or the list takes the colours of the bar it hangs from.
        .foregroundStyle(Color(nsColor: .labelColor))
    }

    private func row(_ index: Int) -> some View {
        let entry = entries[index]
        return Button {
            pick(entry)
        } label: {
            HStack(spacing: 4) {
                // Hidden rather than left out, so that every row has the same indent.
                Image(systemName: "arrowtriangle.right.fill")
                    .font(.system(size: 8))
                    .opacity(index == current ? 1 : 0)
                    .accessibilityHidden(true)
                Text(entry.title)
                    .lineLimit(1)
                    .fontWeight(index == current ? .semibold : .regular)
            }
            .padding(.leading, CGFloat(entry.depth) * 14 + 2)
            .frame(maxWidth: .infinity, minHeight: rowHeight, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(index == current ? .isSelected : [])
        .id(Optional(index))
    }
}
