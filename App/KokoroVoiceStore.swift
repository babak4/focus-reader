// The folder the reader puts the Kokoro model and voices in. It is only ever read.
import Foundation
import ReaderCore

enum KokoroVoiceStore {
    private static let directory =
        URL.applicationSupportDirectory.appending(path: "FocusReader/Kokoro")

    static var modelURL: URL { directory.appending(path: "kokoro-v1_0.safetensors") }

    static func voiceURL(key: String) -> URL {
        voicesDirectory.appending(path: "\(key).npy")
    }

    /// The voices to offer, none without a model. Only a glance at the files, as this runs when a
    /// book opens and when the app comes to the front; they are checked in full when loaded.
    static func installedVoices() -> [VoiceInfo] {
        guard hasContent(modelURL) else { return [] }
        // The list of a folder is not to be had through a link to it.
        let files = try? FileManager.default.contentsOfDirectory(
            at: voicesDirectory.resolvingSymlinksInPath(), includingPropertiesForKeys: nil)
        return (files ?? []).compactMap { file in
            guard file.pathExtension == "npy", hasContent(file) else { return nil }
            return kokoroVoice(key: file.deletingPathExtension().lastPathComponent)
        }
    }

    private static var voicesDirectory: URL { directory.appending(path: "voices") }

    /// Whether this is a file with something in it, or a link to one.
    private static func hasContent(_ url: URL) -> Bool {
        let values = try? url.resolvingSymlinksInPath().resourceValues(
            forKeys: [.isRegularFileKey, .fileSizeKey])
        return values?.isRegularFile == true && values?.fileSize ?? 0 > 0
    }
}
