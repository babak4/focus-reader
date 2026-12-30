// Which voices are offered, and which is used.

/// A voice installed on this Mac: one of Apple's, or a neural Kokoro voice.
public struct VoiceInfo: Sendable, Identifiable {
    public let id, name, language: String
    /// 1 is the default quality, 2 enhanced and 3 premium.
    public let quality: Int

    public init(id: String, name: String, language: String, quality: Int) {
        self.id = id
        self.name = name
        self.language = language
        self.quality = quality
    }
}

/// Voices that failed the voice check (docs/voice-check.md). Matched against the end of an
/// identifier, because macOS swaps one version of a voice for another.
public let failedVoiceSuffixes: Set<String> = ["en-IE.Moira"]

/// Starts the identifier of every Kokoro voice, "kokoro.<language>.<key>".
public let kokoroVoicePrefix = "kokoro."

private let georgeID = kokoroVoicePrefix + "en-GB.bm_george"
private let kokoroLabel = " (Kokoro)"
private let systemVoicePrefix = "com.apple.voice."
private let qualityLabels = [2: "Enhanced", 3: "Premium"]

/// The English voices from Apple and Kokoro, less those ending in an `excluded` suffix, in name
/// order. An Apple name says its quality only where the voice is installed at more than one;
/// a Kokoro name always says it is Kokoro, to tell it from an Apple voice of the same name.
public func usableVoices(_ all: [VoiceInfo], excluded: Set<String>) -> [VoiceInfo] {
    let offered = all.filter { voice in
        (voice.id.hasPrefix(systemVoicePrefix) || isKokoro(voice))
            && voice.language.hasPrefix("en-")
            && !excluded.contains { voice.id.hasSuffix($0) }
    }
    let versions = Dictionary(grouping: offered, by: nameAndLanguage).mapValues(\.count)
    let named = offered.map { voice in
        var name = plainName(voice)
        let several = versions[nameAndLanguage(voice), default: 0] > 1
        if isKokoro(voice) {
            name += kokoroLabel
        } else if several, let label = qualityLabels[voice.quality] {
            name += " (\(label))"
        }
        return VoiceInfo(
            id: voice.id, name: name, language: voice.language, quality: voice.quality)
    }
    func order(_ voice: VoiceInfo) -> (String, Int, String, Int, String) {
        (plainName(voice), isKokoro(voice) ? 1 : 0, voice.language, voice.quality, voice.id)
    }
    return named.sorted { order($0) < order($1) }
}

/// Kokoro's George where it is installed. Otherwise an Apple voice before any Kokoro one,
/// whatever their qualities: Kokoro needs downloaded files and far more of the Mac, so any other
/// Kokoro voice is for the reader to choose. Then the best quality, the system's region (such as
/// "GB") and Samantha.
public func defaultVoice(_ usable: [VoiceInfo], region: String) -> VoiceInfo? {
    if let george = usable.first(where: { $0.id == georgeID }) { return george }
    func rank(_ voice: VoiceInfo) -> (Int, Int, Int, Int) {
        (
            isKokoro(voice) ? 0 : 1,
            voice.quality,
            voice.language.hasSuffix("-" + region) ? 1 : 0,
            voice.id.hasSuffix(".Samantha") ? 1 : 0
        )
    }
    return usable.max { rank($0) < rank($1) }
}

/// The saved voice; if it is gone, the same voice at another quality; failing that, the default.
public func resolveVoice(saved: String?, usable: [VoiceInfo], region: String) -> VoiceInfo? {
    if let saved {
        if let voice = usable.first(where: { $0.id == saved }) { return voice }
        let same = usable.filter { nameAndLanguage($0.id) == nameAndLanguage(saved) }
        if let voice = same.max(by: { $0.quality < $1.quality }) { return voice }
    }
    return defaultVoice(usable, region: region)
}

/// The end of an identifier, such as "en-GB.Daniel", which every quality of a voice shares.
private func nameAndLanguage(_ id: String) -> String {
    id.split(separator: ".").suffix(2).joined(separator: ".")
}

private func nameAndLanguage(_ voice: VoiceInfo) -> String {
    nameAndLanguage(voice.id)
}

private func isKokoro(_ voice: VoiceInfo) -> Bool {
    voice.id.hasPrefix(kokoroVoicePrefix)
}

/// The name without any quality or "Kokoro" put after it.
private func plainName(_ voice: VoiceInfo) -> String {
    let labels = qualityLabels.values.map { " (\($0))" } + [kokoroLabel]
    for label in labels where voice.name.hasSuffix(label) {
        return String(voice.name.dropLast(label.count))
    }
    return voice.name
}
