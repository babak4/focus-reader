import Testing

@testable import ReaderCore

private func voice(
    _ name: String, _ language: String = "en-US", quality: Int = 1, kind: String = "compact",
    shown: String? = nil
) -> VoiceInfo {
    VoiceInfo(
        id: "com.apple.voice.\(kind).\(language).\(name)", name: shown ?? name,
        language: language, quality: quality)
}

private let samantha = voice("Samantha")
private let daniel = voice("Daniel", "en-GB")
private let karen = voice("Karen", "en-AU", kind: "super-compact")

private func usable(_ all: [VoiceInfo]) -> [VoiceInfo] {
    usableVoices(all, excluded: failedVoiceSuffixes)
}

struct VoiceCatalogTests {
    @Test func onlyApplesEnglishVoicesThatPassedTheCheckAreListed() {
        let others = [
            voice("Moira", "en-IE"),
            voice("Moira", "en-IE", kind: "super-compact"),
            voice("Thomas", "fr-FR"),
            VoiceInfo(
                id: "com.apple.eloquence.en-US.Rocko", name: "Rocko", language: "en-US",
                quality: 1),
            VoiceInfo(
                id: "com.apple.speech.synthesis.voice.Zarvox", name: "Zarvox", language: "en-US",
                quality: 1),
        ]

        let list = usable(others + [samantha, daniel, karen])

        #expect(list.map(\.name) == ["Daniel", "Karen", "Samantha"])
    }

    @Test func aVoiceAtSeveralQualitiesSaysWhichIsWhich() {
        let list = usable([
            voice("Samantha", quality: 2, kind: "enhanced", shown: "Samantha (Enhanced)"),
            samantha,
            voice("Ava", quality: 3, kind: "premium", shown: "Ava (Premium)"),
            voice("Zoe", quality: 3, kind: "premium"),
            voice("Zoe", quality: 2, kind: "enhanced"),
        ])

        #expect(
            list.map(\.name)
                == ["Ava", "Samantha", "Samantha (Enhanced)", "Zoe (Enhanced)", "Zoe (Premium)"])
    }

    @Test func theDefaultIsTheBestQualityBeforeAnythingElse() {
        let premium = voice("Zoe", quality: 3, kind: "premium")
        let kate = voice("Kate", "en-GB", quality: 2, kind: "enhanced")
        let list = usable([samantha, daniel, kate, premium])

        #expect(defaultVoice(list, region: "GB")?.id == premium.id)
    }

    @Test func amongEqualsTheSystemsRegionWins() {
        #expect(defaultVoice(usable([samantha, daniel, karen]), region: "GB")?.id == daniel.id)
        #expect(defaultVoice(usable([samantha, daniel, karen]), region: "AU")?.id == karen.id)
    }

    @Test func thenSamantha() {
        #expect(defaultVoice(usable([samantha, daniel, karen]), region: "IE")?.id == samantha.id)
    }

    @Test func noVoiceMeansNoDefault() {
        #expect(defaultVoice([], region: "US") == nil)
        #expect(resolveVoice(saved: samantha.id, usable: [], region: "US") == nil)
    }

    @Test func aSavedVoiceThatIsStillThereIsKept() {
        let list = usable([samantha, daniel])

        #expect(resolveVoice(saved: daniel.id, usable: list, region: "US")?.id == daniel.id)
    }

    @Test func aSavedVoiceThatMovedToAnotherQualityIsFollowed() {
        let list = usable([samantha, daniel, voice("Daniel")])

        let found = resolveVoice(
            saved: "com.apple.voice.super-compact.en-GB.Daniel", usable: list, region: "US")

        #expect(found?.id == daniel.id)
    }

    @Test func aSavedVoiceThatIsGoneFallsBackToTheDefault() {
        let list = usable([samantha, daniel])
        let gone = "com.apple.voice.compact.en-IN.Rishi"

        #expect(resolveVoice(saved: gone, usable: list, region: "GB")?.id == daniel.id)
        #expect(resolveVoice(saved: nil, usable: list, region: "US")?.id == samantha.id)
    }
}
