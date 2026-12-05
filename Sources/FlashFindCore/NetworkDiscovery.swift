import Foundation

public struct DiscoveredDevice: Identifiable, Equatable, Sendable {

    public var name: String

    public var host: String
    public var port: Int

    public var serviceType: String
    public var origin: Origin

    public var alreadyAdded: Bool

    public var model: String?

    public var serviceTypes: Set<String>

    public var kind: DeviceKind

    public enum Origin: String, Sendable {

        case bonjour

        case probe
    }

    public init(name: String, host: String, port: Int, serviceType: String = "",
                origin: Origin = .bonjour, alreadyAdded: Bool = false,
                model: String? = nil, serviceTypes: Set<String> = [],
                kind: DeviceKind = .unknown) {
        self.name = name
        self.host = host
        self.port = port
        self.serviceType = serviceType
        self.origin = origin
        self.alreadyAdded = alreadyAdded
        self.model = model
        self.serviceTypes = serviceTypes
        self.kind = kind
    }

    public var id: String { "\(host):\(port)" }

    public var vendorHint: NASSourceConfig.Vendor? {
        NetworkDiscovery.vendorHint(forServiceType: serviceType)
    }

    public var addressText: String { port > 0 ? "\(host):\(port)" : host }
}

public enum NetworkDiscovery {

    private static let typeOnlyServiceTypes = [
        "_device-info._tcp",
        "_airplay._tcp",
        "_ipp._tcp",
        "_diskstation._tcp",
        "_qnap._tcp",
    ]

    public static let browsedServiceTypes = [
        "_smb._tcp",
        "_webdav._tcp",
        "_webdavs._tcp",
        "_afpovertcp._tcp",
        "_synology-dsm._tcp",
    ] + typeOnlyServiceTypes

    public static let browsedTypeOnlyServiceTypes: Set<String> = Set(typeOnlyServiceTypes)

    public static func vendorHint(forServiceType serviceType: String) -> NASSourceConfig.Vendor? {

        switch DeviceClassifier.normalize(serviceType) {
        case "_synology-dsm._tcp", "_diskstation._tcp":
            return .synology
        case "_qnap._tcp":
            return .qnap

        default:
            return nil
        }
    }

    public static let probePorts = [5001, 5003, 5000, 5002, 5005, 445]

    public static let probeConcurrency = 20

    public static let probeTimeout: Double = 0.9

    public static func isPrivateIPv4(_ host: String) -> Bool {
        guard let value = ipv4Value(host) else { return false }

        if value >> 24 == 10 { return true }

        if value >> 24 == 172, (value >> 16) & 0xFF >= 16, (value >> 16) & 0xFF <= 31 { return true }

        if value >> 24 == 192, (value >> 16) & 0xFF == 168 { return true }
        return false
    }

    public static func subnetHosts(localAddress: String, netmask: String) -> [String] {
        guard let ip = ipv4Value(localAddress),
              let mask = ipv4Value(netmask),
              isPrivateIPv4(localAddress) else { return [] }

        let maskBits = mask.nonzeroBitCount
        guard maskBits >= 1 else { return [] }
        let effectiveBits = min(max(maskBits, 24), 30)
        let hostBits = 32 - effectiveBits
        let hostCount = 1 << hostBits

        let rawHostBits = 32 - maskBits
        let base = rawHostBits > 8 ? (ip & 0xFFFFFF00) : (ip & mask)

        var hosts: [String] = []
        hosts.reserveCapacity(hostCount)
        for offset in 1..<max(hostCount - 1, 1) {
            let candidate = base | UInt32(offset)
            if candidate == ip { continue }
            hosts.append(stringValue(candidate))
        }
        return hosts
    }

    public static func shownByDefault(_ devices: [DiscoveredDevice]) -> [DiscoveredDevice] {
        devices.filter { $0.kind.shownInDefaultList }
    }

    public static func makeDevices(from merged: [MergedDevice],
                                   existing: [NASSourceConfig]) -> [DiscoveredDevice] {
        let existingHosts = Set(existing.map { $0.hostName }.filter { !$0.isEmpty })
        return merged.map { device in
            let classification = DeviceClassifier.classify(device.evidence)

            let serviceType = device.evidence.serviceTypes
                .sorted()
                .first { vendorHint(forServiceType: $0) != nil }
                ?? device.evidence.serviceTypes.sorted().first
                ?? ""
            return DiscoveredDevice(
                name: device.displayName,
                host: device.host,
                port: device.bestPort,
                serviceType: serviceType,
                origin: device.evidence.sources.contains(.bonjour) ? .bonjour : .probe,
                alreadyAdded: existingHosts.contains(device.host)
                    || device.additionalHosts.contains(where: { existingHosts.contains($0) }),
                model: device.model,
                serviceTypes: device.evidence.serviceTypes,
                kind: classification.kind)
        }
        .sorted { lhs, rhs in

            if lhs.alreadyAdded != rhs.alreadyAdded { return !lhs.alreadyAdded }
            if lhs.kind != rhs.kind { return kindRank(lhs.kind) < kindRank(rhs.kind) }
            let l = ipv4Value(lhs.host) ?? 0
            let r = ipv4Value(rhs.host) ?? 0
            if l != r { return l < r }
            return lhs.host < rhs.host
        }
    }

    static func kindRank(_ kind: DeviceKind) -> Int {
        switch kind {
        case .nas: return 0
        case .fileServer: return 1
        case .unknown: return 2
        case .computer: return 3
        case .appliance: return 4
        }
    }

    static func portRank(_ port: Int) -> Int {
        switch port {
        case 5001: return 0
        case 5003: return 1
        case 5000: return 2
        case 5002: return 3
        case 5005: return 4
        case 443:  return 5
        case 445:  return 6
        case 80:   return 7
        case 8080: return 8
        case 548:  return 9
        default:   return 10
        }
    }

    public static func ipv4Value(_ text: String) -> UInt32? {
        let parts = text.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard let octet = UInt32(part), octet <= 255, !part.isEmpty else { return nil }
            value = (value << 8) | octet
        }
        return value
    }

    public static func stringValue(_ value: UInt32) -> String {
        "\((value >> 24) & 0xFF).\((value >> 16) & 0xFF).\((value >> 8) & 0xFF).\(value & 0xFF)"
    }
}
