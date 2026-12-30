// The files a Kokoro voice needs: what they are called, and whether they are whole.
import CryptoKit
import Foundation

public enum KokoroFileError: Error {
    /// Missing, or not to be opened.
    case unreadable
    /// Cut short, or not the kind of file it should be.
    case damaged
    /// A whole model, but with other names for its parts than the Kokoro package looks up.
    case wrongModel
}

/// The voice in the file "<key>.npy", such as "af_heart", or nil if the key is not an English
/// voice's: "a" is American, "b" British, then "f" or "m" and the name.
public func kokoroVoice(key: String) -> VoiceInfo? {
    // Only these, so that a file name never puts a dot or a slash into an identifier.
    guard key.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_") }) else {
        return nil
    }
    let language: String
    switch key.prefix(3) {
    case "af_", "am_": language = "en-US"
    case "bf_", "bm_": language = "en-GB"
    default: return nil
    }
    let words = key.dropFirst(3).split(separator: "_")
    guard !words.isEmpty else { return nil }
    let name = words.map { $0.prefix(1).uppercased() + $0.dropFirst() }.joined(separator: " ")
    return VoiceInfo(
        id: "\(kokoroVoicePrefix)\(language).\(key)", name: name, language: language, quality: 1)
}

/// The key in a Kokoro voice's identifier.
public func kokoroVoiceKey(id: String) -> String? {
    guard let key = id.split(separator: ".").last.map(String.init), kokoroVoice(key: key)?.id == id
    else { return nil }
    return key
}

/// The digest of the listing of the Kokoro model's tensors: a line "name type shape" for each, in
/// order of name, with the dimensions of the shape joined by commas.
private let kokoroTensorDigest = "b5600ce01678c9f7df7e59fdad61de06f4b911517b9fc42cd6769a777f70d2e5"

/// Far above the length of the model's own header, which is some 60 kB.
private let longestHeader = 4 << 20

/// Throws unless the file is a whole safetensors model with the expected names, types
/// and shapes. The Kokoro package ends the process on most bad models, and speaks noise from one that is cut short.
public func checkKokoroModel(at url: URL) throws {
    try checkKokoroModel(at: url, tensorDigest: kokoroTensorDigest)
}

/// The check against another model's tensors, so that tests can use tiny files.
func checkKokoroModel(at url: URL, tensorDigest: String) throws {
    try reading(url) { file, size in
        // An 8 byte header length, a JSON header, then the tensors.
        guard let start = try file.read(upToCount: 8), start.count == 8 else {
            throw KokoroFileError.damaged
        }
        let length = start.reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
        // Checked before reading, so that a wild length is never allocated.
        guard length > 0, length <= size - 8, length <= longestHeader,
            let json = try file.read(upToCount: Int(length)),
            let header = try? JSONSerialization.jsonObject(with: json) as? [String: Any]
        else { throw KokoroFileError.damaged }
        let ends = header.values.compactMap {
            (($0 as? [String: Any])?["data_offsets"] as? [Int])?.last
        }
        // Subtracting, as adding to an end from the file could overflow.
        guard ends.max() == Int(size - 8 - length) else { throw KokoroFileError.damaged }
        guard digest(ofTensorsIn: header) == tensorDigest else { throw KokoroFileError.wrongModel }
    }
}

private func digest(ofTensorsIn header: [String: Any]) -> String {
    let listing = header.keys.filter { $0 != "__metadata__" }.sorted().map { name in
        let tensor = header[name] as? [String: Any]
        let shape = (tensor?["shape"] as? [Int])?.map(String.init).joined(separator: ",")
        return "\(name) \(tensor?["dtype"] as? String ?? "") \(shape ?? "")\n"
    }
    return SHA256.hash(data: Data(listing.joined().utf8)).map { String(format: "%02x", $0) }.joined()
}

/// Throws unless the file is a whole voice: a .npy file of 510 x 1 x 256 four byte numbers. MLX
/// reads one that is cut short without complaint.
public func checkKokoroVoice(at url: URL) throws {
    try reading(url) { file, size in
        // The magic bytes, version 1.0 and the length of the header that comes before the numbers.
        guard let start = try file.read(upToCount: 10), start.count == 10,
            start.starts(with: [0x93] + Array("NUMPY".utf8) + [1, 0])
        else { throw KokoroFileError.damaged }
        let header = UInt64(start[8]) | UInt64(start[9]) << 8
        guard size == 10 + header + 510 * 256 * 4 else { throw KokoroFileError.damaged }
    }
}

/// Opens a file for a check, giving its size. Unlike the file's attributes, seeking to the end
/// follows a symbolic link.
private func reading(_ url: URL, _ check: (FileHandle, UInt64) throws -> Void) throws {
    do {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd()
        try file.seek(toOffset: 0)
        try check(file, size)
    } catch let error as KokoroFileError {
        throw error
    } catch {
        throw KokoroFileError.unreadable
    }
}
