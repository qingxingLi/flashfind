import Foundation
import CryptoKit

public struct FileID: Hashable, Sendable, CustomStringConvertible {

    public static let prefix = "ff1_"

    public static let hexLength = 32

    public static let separator: UInt8 = 0x1F

    public static let pathTag = "path:"

    public static let maxSourceIDBytes = 128

    public let value: String

    private init(value: String) {
        self.value = value
    }

    public var description: String { value }

    public enum MakeError: Error, Equatable, Sendable {

        case unusableSourceID

        case unsafePath
    }

    public static func make(sourceID: String, canonicalRelativePath: String) throws -> FileID {
        guard isUsable(sourceID) else { throw MakeError.unusableSourceID }
        let canonical = canonicalRelativePath.precomposedStringWithCanonicalMapping
        guard RelativePath.isSafe(canonical) else { throw MakeError.unsafePath }
        let digest = DigestHex.prefix(preimage(sourceID: sourceID, canonicalPath: canonical),
                                      characters: hexLength)
        return FileID(value: prefix + digest)
    }

    public static func parse(_ value: String) -> FileID? {
        guard value.hasPrefix(prefix), value.count == prefix.count + hexLength else { return nil }
        let hex = value.dropFirst(prefix.count)
        guard hex.allSatisfy({ $0.isHexDigit && !$0.isUppercase }) else { return nil }
        return FileID(value: value)
    }

    static func preimage(sourceID: String, canonicalPath: String) -> Data {
        var data = Data(sourceID.utf8)
        data.append(separator)
        data.append(contentsOf: Data(pathTag.utf8))
        data.append(contentsOf: Data(canonicalPath.utf8))
        return data
    }

    static func isUsable(_ sourceID: String) -> Bool {
        guard !sourceID.isEmpty, sourceID.utf8.count <= maxSourceIDBytes else { return false }
        return sourceID.unicodeScalars.allSatisfy { scalar in
            let value = scalar.value
            let isControl = value < 0x20 || (value >= 0x7F && value <= 0x9F)
            return !isControl && value != UInt32(separator)
        }
    }
}

enum DigestHex {

    static func prefix(_ data: Data, characters: Int) -> String {
        precondition(characters % 2 == 0, "hex 前缀必须是整字节")
        let digest = SHA256.hash(data: data)
        var hex = String()
        hex.reserveCapacity(64)
        for byte in digest {
            hex.append(Character(UnicodeScalar(hexDigits[Int(byte >> 4)])))
            hex.append(Character(UnicodeScalar(hexDigits[Int(byte & 0x0F)])))
            if hex.count >= characters { break }
        }
        return String(hex.prefix(characters))
    }

    private static let hexDigits: [UInt8] = Array("0123456789abcdef".utf8)
}
