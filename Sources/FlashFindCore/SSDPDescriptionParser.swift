import Foundation

public enum SSDPDescriptionParser {

    public static func parse(_ xml: String) -> SSDPIdentity {
        var identity = SSDPIdentity()
        identity.deviceType = firstTag("deviceType", in: xml)
        identity.friendlyName = firstTag("friendlyName", in: xml)
        identity.manufacturer = firstTag("manufacturer", in: xml)
        identity.modelName = firstTag("modelName", in: xml)
        identity.modelDescription = firstTag("modelDescription", in: xml)
        identity.serialNumber = firstTag("serialNumber", in: xml)
        return identity
    }

    public static func vendorHint(fromServerHeader server: String?) -> NASSourceConfig.Vendor? {
        guard let server, !server.isEmpty else { return nil }
        let lower = server.lowercased()
        if lower.contains("synology") { return .synology }
        if lower.contains("qnap") { return .qnap }
        return nil
    }


    static func firstTag(_ tag: String, in xml: String) -> String? {
        let open = "<" + tag + ">"
        guard let startRange = xml.range(of: open) else { return nil }
        let close = "</" + tag + ">"
        let searchFrom = startRange.upperBound
        guard let endRange = xml.range(of: close, range: searchFrom..<xml.endIndex) else { return nil }
        let raw = String(xml[searchFrom..<endRange.lowerBound])
        let decoded = decodeEntities(raw).trimmingCharacters(in: .whitespacesAndNewlines)
        return decoded.isEmpty ? nil : decoded
    }

    private static func decodeEntities(_ raw: String) -> String {
        var text = raw
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&apos;", with: "'")
        text = decodeNumericEntities(text)
        return text.replacingOccurrences(of: "&amp;", with: "&")
    }

    private static func decodeNumericEntities(_ text: String) -> String {
        guard text.contains("&#") else { return text }
        var result = ""
        result.reserveCapacity(text.count)
        var index = text.startIndex
        while let amp = text[index...].firstIndex(of: "&") {
            result += text[index..<amp]
            guard let semicolon = text[amp...].firstIndex(of: ";") else {
                result += text[amp...]
                return result
            }
            let body = text[text.index(after: amp)..<semicolon]
            var value: UInt32?
            if body.hasPrefix("#x") || body.hasPrefix("#X") {
                value = UInt32(body.dropFirst(2), radix: 16)
            } else if body.hasPrefix("#") {
                value = UInt32(body.dropFirst(), radix: 10)
            }
            if let value, let scalar = Unicode.Scalar(value) {
                result.unicodeScalars.append(scalar)
            } else {
                result += text[amp...semicolon]
            }
            index = text.index(after: semicolon)
        }
        result += text[index...]
        return result
    }
}
