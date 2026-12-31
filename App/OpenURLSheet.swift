// The sheet that asks for the address of a web page to read.
import AppKit
import ReaderCore
import SwiftUI

/// What is said of an address that was typed and cannot be one.
let invalidAddressMessage = "Enter a valid web address (http or https)."

struct OpenURLSheet: View {
    let model: AppModel
    let palette: Palette

    @State private var address = ""
    /// What was submitted is not an address, and has not been changed since.
    @State private var rejected = false
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Open URL").font(.system(size: 15, weight: .semibold))
            TextField(
                "Web address", text: $address,
                prompt: Text(verbatim: "https://example.com/article")
            )
            .labelsHidden()
            .textFieldStyle(.roundedBorder)
            .autocorrectionDisabled()
            .focused($focused)
            .onChange(of: address) { rejected = false }
            // Always there, so that the hint moves nothing.
            Text(rejected ? invalidAddressMessage : " ")
                .font(.system(size: 11))
                .foregroundStyle(Color(nsColor: palette.soft))
                .accessibilityHidden(!rejected)
            HStack(spacing: 8) {
                Spacer()
                Button("Cancel") { model.showOpenURL = false }
                    .buttonStyle(ReaderButtonStyle(palette: palette))
                    .keyboardShortcut(.cancelAction)
                Button("Open", action: submit)
                    .buttonStyle(ReaderButtonStyle(palette: palette, isMain: true))
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 420)
        .foregroundStyle(Color(nsColor: palette.text))
        .background(Color(nsColor: palette.background))
        .onAppear { focused = true }
        .background(LetsAppQuit())
        .task { await offerCopiedAddress() }
    }

    private func submit() {
        if normalizeWebURL(address) == nil {
            rejected = true
        } else {
            model.openURLString(address)
        }
    }

    /// Fills in an address on the clipboard. The text is read only once the system, which can
    /// tell without showing its paste alert, says it is likely to be one.
    private func offerCopiedAddress() async {
        #if DEBUG
            // A run with no one at it has no business with the reader's clipboard.
            if DebugOptions(ProcessInfo.processInfo.arguments).isAutomated { return }
        #endif
        let pasteboard = NSPasteboard.general
        guard pasteboard.accessBehavior != .alwaysDeny,
            let found = try? await pasteboard.detectedPatterns(for: [\.probableWebURL]),
            found.contains(\.probableWebURL),
            // Not over what the reader has begun to type.
            address.isEmpty,
            let copied = pasteboard.string(forType: .string).flatMap(copiedWebAddress)
        else { return }
        address = copied
    }
}

/// A sheet holds up quitting and logging out unless told otherwise, and nothing here is lost by it.
private struct LetsAppQuit: NSViewRepresentable {
    func makeNSView(context: Context) -> LetsAppQuitView { LetsAppQuitView() }

    func updateNSView(_ view: LetsAppQuitView, context: Context) {}
}

private final class LetsAppQuitView: NSView {
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        window?.preventsApplicationTerminationWhenModal = false
    }
}
