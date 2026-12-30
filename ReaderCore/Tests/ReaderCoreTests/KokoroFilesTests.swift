import CryptoKit
import Foundation
import Testing

@testable import ReaderCore

private let expectedTensor = "bert.encoder.albert_layer_groups.0.albert_layers.0.ffn.weight"

/// The digest of the listing of the two tensors in a file from `model()`.
private let expectedDigest = SHA256.hash(data: Data("\(expectedTensor) F32 1,1\nhead.weight F16 2\n".utf8))
    .map { String(format: "%02x", $0) }.joined()

/// A safetensors file of two four byte tensors, or a damaged or different one.
private func model(
    tensor: String = expectedTensor, type: String = "F32", shape: String = "[1,1]", data: Int = 8,
    length: UInt64? = nil
) -> Data {
    let header = Data(
        #"""
        {"__metadata__":{"format":"mlx"},
        "head.weight":{"dtype":"F16","shape":[2],"data_offsets":[4,8]},
        "\#(tensor)":{"dtype":"\#(type)","shape":\#(shape),"data_offsets":[0,4]}}
        """#.utf8)
    var file = withUnsafeBytes(of: (length ?? UInt64(header.count)).littleEndian) { Data($0) }
    file += header
    file += Data(count: data)
    return file
}

/// A version 1.0 .npy file with a header of 118 bytes, as NumPy writes them.
private func voiceFile(data: Int = 510 * 256 * 4) -> Data {
    Data([0x93] + Array("NUMPY".utf8) + [1, 0, 118, 0]) + Data(count: 118 + data)
}

private func checkTinyModel(_ url: URL) throws {
    try checkKokoroModel(at: url, tensorDigest: expectedDigest)
}

/// Runs a check on a file with these bytes, or on a missing file for nil.
private func check(_ bytes: Data?, _ check: (URL) throws -> Void) throws {
    let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
    try bytes?.write(to: url)
    defer { try? FileManager.default.removeItem(at: url) }
    try check(url)
}

struct KokoroFilesTests {
    @Test(arguments: [
        ("af_heart", "en-US", "Heart"), ("am_adam", "en-US", "Adam"),
        ("bf_emma", "en-GB", "Emma"), ("bm_george", "en-GB", "George"),
        ("af_bella_v2", "en-US", "Bella V2"),
    ])
    func anEnglishKeyNamesItsVoice(key: String, language: String, name: String) throws {
        let voice = try #require(kokoroVoice(key: key))

        #expect(voice.id == "kokoro.\(language).\(key)")
        #expect(voice.name == name)
        #expect(voice.language == language)
        #expect(voice.quality == 1)
        #expect(kokoroVoiceKey(id: voice.id) == key)
    }

    @Test(arguments: [
        "", "af", "af_", "af__", "heart", "jf_alpha", "AF_heart", "af_he.art", "af_he/art",
        "af_../x", "af_he art", "af_zoë", "._af_heart",
    ])
    func anyOtherKeyIsNoVoice(key: String) {
        #expect(kokoroVoice(key: key) == nil)
        #expect(kokoroVoiceKey(id: "kokoro.en-US.\(key)") == nil)
    }

    @Test(arguments: [
        "af_heart", "kokoro.af_heart", "kokoro.en-GB.af_heart", "kokoro.en-US.x.af_heart",
        "com.apple.voice.compact.en-US.Samantha",
    ])
    func anIdThatIsNotAKokoroVoicesHasNoKey(id: String) {
        #expect(kokoroVoiceKey(id: id) == nil)
    }

    @Test func aWholeModelPasses() throws {
        try check(model(), checkTinyModel)
    }

    @Test(arguments: [
        Data(), Data([1, 2, 3]),
        // Cut inside the header, and inside the tensors.
        model().prefix(20), model(data: 7), model(data: 9),
        // Lengths no file could have, which must neither overflow nor be allocated.
        model(length: .max), model(length: 1 << 62), model(length: 0),
        Data([2, 0, 0, 0, 0, 0, 0, 0]) + Data("[]".utf8),
    ])
    func aDamagedModelIsRefused(bytes: Data) {
        #expect(throws: KokoroFileError.damaged) { try check(bytes, checkKokoroModel) }
    }

    @Test func aTensorThatEndsPastAnyFileIsRefusedWithoutOverflowing() {
        let header = Data(#"{"\#(expectedTensor)":{"data_offsets":[0,9223372036854775807]}}"#.utf8)
        let bytes = withUnsafeBytes(of: UInt64(header.count).littleEndian) { Data($0) } + header

        #expect(throws: KokoroFileError.damaged) { try check(bytes, checkKokoroModel) }
    }

    @Test(arguments: [
        model(tensor: "bert.encoder.albertLayerGroups.0.weight"), model(type: "I32"), model(shape: "[1]"),
        model(shape: "[1,1,1]"),
    ])
    func aModelWithOtherTensorsIsRefused(bytes: Data) {
        #expect(throws: KokoroFileError.wrongModel) { try check(bytes, checkTinyModel) }
    }

    @Test func aModelOtherThanKokorosIsRefused() {
        #expect(throws: KokoroFileError.wrongModel) { try check(model(), checkKokoroModel) }
    }

    @Test func aHeaderOfManyMegabytesIsRefused() {
        let header = Data("{}".utf8) + Data(repeating: 0x20, count: 5 << 20)
        let bytes = withUnsafeBytes(of: UInt64(header.count).littleEndian) { Data($0) } + header

        #expect(throws: KokoroFileError.damaged) { try check(bytes, checkKokoroModel) }
    }

    @Test func aWholeVoicePasses() throws {
        try check(voiceFile(), checkKokoroVoice)
    }

    @Test(arguments: [
        Data(), Data(count: 200), voiceFile().prefix(9), voiceFile().prefix(60),
        voiceFile(data: 510 * 256 * 4 - 1), voiceFile(data: 510 * 256 * 4 + 1),
    ])
    func aDamagedVoiceIsRefused(bytes: Data) {
        #expect(throws: KokoroFileError.damaged) { try check(bytes, checkKokoroVoice) }
    }

    @Test func aMissingFileCannotBeRead() {
        #expect(throws: KokoroFileError.unreadable) { try check(nil, checkKokoroModel) }
        #expect(throws: KokoroFileError.unreadable) { try check(nil, checkKokoroVoice) }
    }
}
