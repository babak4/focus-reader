// Which of the system's voices are offered, and which is used.

/// A voice installed on this Mac.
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

private let systemVoicePrefix = "com.apple.voice."
private let qualityLabels = [2: "Enhanced", 3: "Premium"]

/// Apple's English voices, less those ending in an `excluded` suffix, in name order. A name
/// says its quality only where the voice is installed at more than one.
public func usableVoices(_ all: [VoiceInfo], excluded: Set<String>) -> [VoiceInfo] {
    let offered = all.filter { voice in
        voice.id.hasPrefix(systemVoicePrefix) && voice.language.hasPrefix("en-")
            && !excluded.contains { voice.id.hasSuffix($0) }
    }
    let versions = Dictionary(grouping: offered, by: nameAndLanguage).mapValues(\.count)
    let named = offered.map { voice in
        var name = plainName(voice)
        let several = versions[nameAndLanguage(voice), default: 0] > 1
        if several, let label = qualityLabels[voice.quality] {
            name += " (\(label))"
        }
        return VoiceInfo(
            id: voice.id, name: name, language: voice.language, quality: voice.quality)
    }
    return named.sorted {
        (plainName($0), $0.language, $0.quality, $0.id)
            < (plainName($1), $1.language, $1.quality, $1.id)
    }
}

/// The best quality, then the system's region (such as "GB"), then Samantha.
public func defaultVoice(_ usable: [VoiceInfo], region: String) -> VoiceInfo? {
    func rank(_ voice: VoiceInfo) -> (Int, Int, Int) {
        (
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

/// The name without any quality the system has put after it.
private func plainName(_ voice: VoiceInfo) -> String {
    for label in qualityLabels.values where voice.name.hasSuffix(" (\(label))") {
        return String(voice.name.dropLast(label.count + 3))
    }
    return voice.name
}
