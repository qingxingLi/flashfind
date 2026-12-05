import Foundation

public struct SynologyResponse: Equatable, Sendable {

    public var packetType: UInt32?

    public var serverName: String?

    public var ip: String?

    public var netmask: String?

    public var gateway: String?

    public var dns: String?

    public var ipAssignment: UInt32?

    public var mac: String?

    public var clientIPSeenByNAS: String?

    public var state: UInt32?

    public var dsmBuild: UInt32?

    public var platform: String?

    public var shortSerialFragment: String?

    public var dsmHTTPPort: Int?

    public var dsmHTTPSPort: Int?

    public var dsmVersion: String?

    public var model: String?

    public var serial: String?

    public var product: String?

    public var responderAddress: String?

    public var encrypted: Bool

    public init(packetType: UInt32? = nil,
                serverName: String? = nil,
                ip: String? = nil,
                netmask: String? = nil,
                gateway: String? = nil,
                dns: String? = nil,
                ipAssignment: UInt32? = nil,
                mac: String? = nil,
                clientIPSeenByNAS: String? = nil,
                state: UInt32? = nil,
                dsmBuild: UInt32? = nil,
                platform: String? = nil,
                shortSerialFragment: String? = nil,
                dsmHTTPPort: Int? = nil,
                dsmHTTPSPort: Int? = nil,
                dsmVersion: String? = nil,
                model: String? = nil,
                serial: String? = nil,
                product: String? = nil,
                responderAddress: String? = nil,
                encrypted: Bool = false) {
        self.packetType = packetType
        self.serverName = serverName
        self.ip = ip
        self.netmask = netmask
        self.gateway = gateway
        self.dns = dns
        self.ipAssignment = ipAssignment
        self.mac = mac
        self.clientIPSeenByNAS = clientIPSeenByNAS
        self.state = state
        self.dsmBuild = dsmBuild
        self.platform = platform
        self.shortSerialFragment = shortSerialFragment
        self.dsmHTTPPort = dsmHTTPPort
        self.dsmHTTPSPort = dsmHTTPSPort
        self.dsmVersion = dsmVersion
        self.model = model
        self.serial = serial
        self.product = product
        self.responderAddress = responderAddress
        self.encrypted = encrypted
    }

    var completeness: Int {
        var score = 0
        for value in [model, serial, mac, serverName, dsmVersion, platform] {
            if value != nil { score += 1 }
        }
        if dsmHTTPSPort != nil { score += 1 }
        if dsmHTTPPort != nil { score += 1 }
        return score
    }
}

public enum SynologyDiscoveryPacket {

    public static let discoveryPort: UInt16 = 9999

    public static let magic = Data([0x12, 0x34, 0x56, 0x78, 0x53, 0x59, 0x4E, 0x4F])

    public static let encryptedMagic = Data([0x12, 0x34, 0x55, 0x66, 0x53, 0x59, 0x4E, 0x4F])

    public static func buildQuery() -> Data {
        var packet = magic
        packet.append(tlv(0xA4, u32(0x01020000)))
        packet.append(tlv(0x01, u32(1)))
        return packet
    }

    public static func parseResponse(_ data: Data, responderAddress: String? = nil) -> SynologyResponse? {
        guard data.count >= magic.count else { return nil }
        let header = data.prefix(magic.count)

        if header == encryptedMagic {
            return SynologyResponse(responderAddress: responderAddress, encrypted: true)
        }
        guard header == magic else { return nil }

        var response = SynologyResponse(responderAddress: responderAddress)
        var index = data.startIndex + magic.count
        let end = data.endIndex

        while index + 2 <= end {
            let field = data[index]
            let length = Int(data[index + 1])
            index += 2

            guard index + length <= end else { break }
            let value = data[index..<(index + length)]
            index += length
            apply(field: field, value: value, to: &response)
        }

        if response.packetType == 1 { return nil }
        return response
    }

    private static func tlv(_ field: UInt8, _ value: Data) -> Data {
        var out = Data([field, UInt8(value.count)])
        out.append(value)
        return out
    }

    private static func u32(_ value: UInt32) -> Data {
        let little = value.littleEndian
        return Data([UInt8(little & 0xFF),
                     UInt8((little >> 8) & 0xFF),
                     UInt8((little >> 16) & 0xFF),
                     UInt8((little >> 24) & 0xFF)])
    }

    private static func apply(field: UInt8, value: Data, to response: inout SynologyResponse) {
        switch field {
        case 0x01: response.packetType = u32Value(value)
        case 0x11: response.serverName = stringValue(value)
        case 0x12: response.ip = ipValue(value)
        case 0x13: response.netmask = ipValue(value)
        case 0x14: response.gateway = ipValue(value)
        case 0x15: response.dns = ipValue(value)
        case 0x18: response.ipAssignment = u32Value(value)

        case 0x19: response.mac = stringValue(value).map { Self.canonicalMAC($0) }
        case 0x1E: response.clientIPSeenByNAS = ipValue(value)
        case 0x48: response.state = u32Value(value)

        case 0x49: response.dsmBuild = u32Value(value)
        case 0x70: response.platform = stringValue(value)
        case 0x73: response.shortSerialFragment = stringValue(value)
        case 0x75: response.dsmHTTPPort = u32Value(value).map(Int.init)
        case 0x76: response.dsmHTTPSPort = u32Value(value).map(Int.init)
        case 0x77: response.dsmVersion = stringValue(value)
        case 0x78: response.model = stringValue(value)
        case 0xC0: response.serial = stringValue(value)
        case 0xC1: response.product = stringValue(value)
        default:

            break
        }
    }

    static func canonicalMAC(_ raw: String) -> String {
        let hexOnly = raw.filter { $0.isHexDigit }

        guard hexOnly.count == 12 else { return raw.uppercased() }
        var pairs: [String] = []
        var index = hexOnly.startIndex
        for _ in 0..<6 {
            let next = hexOnly.index(index, offsetBy: 2)
            pairs.append(String(hexOnly[index..<next]).uppercased())
            index = next
        }
        return pairs.joined(separator: ":")
    }

    private static func u32Value(_ value: Data) -> UInt32? {
        guard value.count >= 4 else { return nil }
        let bytes = value.prefix(4)
        return bytes.enumerated().reduce(UInt32(0)) { partial, pair in
            partial | (UInt32(pair.element) << (8 * pair.offset))
        }
    }

    private static func ipValue(_ value: Data) -> String? {
        guard value.count == 4 else { return nil }
        return value.map { String($0) }.joined(separator: ".")
    }

    private static func stringValue(_ value: Data) -> String? {
        guard let text = String(data: value, encoding: .utf8) else { return nil }
        let trimmed = text
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "\0", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }
}
