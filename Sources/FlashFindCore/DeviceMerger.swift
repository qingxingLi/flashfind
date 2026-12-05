import Foundation

public enum DiscoverySource: String, Sendable, CaseIterable {

    case synologyDiscovery = "synology-discovery"

    case ssdp

    case bonjour

    case arp

    case tcpProbe = "tcp-probe"
}

public struct SSDPIdentity: Equatable, Sendable {

    public var server: String?

    public var location: String?
    public var manufacturer: String?
    public var modelName: String?
    public var modelDescription: String?
    public var friendlyName: String?

    public var serialNumber: String?

    public var deviceType: String?

    public init(server: String? = nil, location: String? = nil, manufacturer: String? = nil,
                modelName: String? = nil, modelDescription: String? = nil,
                friendlyName: String? = nil, serialNumber: String? = nil,
                deviceType: String? = nil) {
        self.server = server
        self.location = location
        self.manufacturer = manufacturer
        self.modelName = modelName
        self.modelDescription = modelDescription
        self.friendlyName = friendlyName
        self.serialNumber = serialNumber
        self.deviceType = deviceType
    }

    var completeness: Int {
        var score = 0
        for value in [manufacturer, modelName, modelDescription, friendlyName, serialNumber, deviceType] {
            if value != nil { score += 1 }
        }
        return score
    }
}

public struct DeviceEvidence: Equatable, Sendable {

    public var host: String

    public var mac: String?

    public var hostnames: Set<String>

    public var models: Set<String>

    public var serials: Set<String>

    public var serviceTypes: Set<String>

    public var openPorts: Set<Int>

    public var sources: Set<DiscoverySource>

    public var synology: SynologyResponse?

    public var ssdp: SSDPIdentity?

    public var additionalHosts: Set<String>

    public init(host: String,
                mac: String? = nil,
                hostnames: Set<String> = [],
                models: Set<String> = [],
                serials: Set<String> = [],
                serviceTypes: Set<String> = [],
                openPorts: Set<Int> = [],
                sources: Set<DiscoverySource> = [],
                synology: SynologyResponse? = nil,
                ssdp: SSDPIdentity? = nil,
                additionalHosts: Set<String> = []) {
        self.host = host
        self.mac = mac
        self.hostnames = hostnames
        self.models = models
        self.serials = serials
        self.serviceTypes = serviceTypes
        self.openPorts = openPorts
        self.sources = sources
        self.synology = synology
        self.ssdp = ssdp
        self.additionalHosts = additionalHosts
    }

    mutating func merge(_ other: DeviceEvidence) {
        hostnames.formUnion(other.hostnames)
        models.formUnion(other.models)
        serials.formUnion(other.serials)
        serviceTypes.formUnion(other.serviceTypes)
        openPorts.formUnion(other.openPorts)
        sources.formUnion(other.sources)
        additionalHosts.formUnion(other.additionalHosts)
        if mac == nil { mac = other.mac }
        synology = preferred(synology, other.synology) { $0.completeness >= $1.completeness }
        ssdp = preferred(ssdp, other.ssdp) { $0.completeness >= $1.completeness }
    }

    private func preferred<T>(_ lhs: T?, _ rhs: T?, by keepLhs: (T, T) -> Bool) -> T? {
        switch (lhs, rhs) {
        case (nil, let value?): return value
        case (let value?, nil): return value
        case (let lhs?, let rhs?): return keepLhs(lhs, rhs) ? lhs : rhs
        case (nil, nil): return nil
        }
    }
}

public struct MergedDevice: Equatable, Sendable {

    public var host: String

    public var additionalHosts: [String]

    public var evidence: DeviceEvidence

    public var displayName: String

    public var model: String?
    public var mac: String?

    public var bestPort: Int
}

public enum DeviceMerger {

    public static func merge(_ evidence: [DeviceEvidence]) -> [MergedDevice] {

        var byHost: [String: DeviceEvidence] = [:]
        for item in evidence where !item.host.isEmpty {
            if var existing = byHost[item.host] {
                existing.merge(item)
                byHost[item.host] = existing
            } else {
                byHost[item.host] = item
            }
        }
        guard !byHost.isEmpty else { return [] }

        let hosts = byHost.keys.sorted(by: Self.ipLess)
        var parent = Dictionary(uniqueKeysWithValues: hosts.map { ($0, $0) })
        func find(_ host: String) -> String {
            var current = host
            while parent[current] != current {
                current = parent[current]!
            }

            var walker = host
            while parent[walker] != walker {
                let next = parent[walker]!
                parent[walker] = current
                walker = next
            }
            return current
        }
        func union(_ a: String, _ b: String) {
            let rootA = find(a), rootB = find(b)
            guard rootA != rootB else { return }

            if Self.ipLess(rootA, rootB) { parent[rootB] = rootA } else { parent[rootA] = rootB }
        }

        var keyToHost: [String: String] = [:]
        for host in hosts {
            guard let item = byHost[host] else { continue }
            var keys = Set(item.serials.compactMap { normalizeKey($0) })
            if let mac = item.mac, let normalized = normalizeKey(mac) { keys.insert(normalized) }

            if let serial = item.synology?.serial, let normalized = normalizeKey(serial) {
                keys.insert(normalized)
            }
            if let mac = item.synology?.mac, let normalized = normalizeKey(mac) {
                keys.insert(normalized)
            }

            if let serial = item.ssdp?.serialNumber, let normalized = normalizeKey(serial) {
                keys.insert(normalized)
            }

            keys.insert("ip:\(host)")
            for extra in item.additionalHosts { keys.insert("ip:\(extra)") }
            for key in keys {
                if let existing = keyToHost[key] {
                    union(existing, host)
                } else {
                    keyToHost[key] = host
                }
            }
        }

        var groups: [String: [String]] = [:]
        for host in hosts {
            groups[find(host), default: []].append(host)
        }

        var result: [MergedDevice] = []
        for members in groups.values {
            let sortedMembers = members.sorted(by: Self.ipLess)
            let primary = sortedMembers[0]
            guard var combined = byHost[primary] else { continue }
            var extras: Set<String> = combined.additionalHosts
            extras.remove(primary)
            for member in sortedMembers where member != primary {
                if let other = byHost[member] {
                    combined.merge(other)
                    extras.insert(member)
                    extras.formUnion(other.additionalHosts)
                }
            }
            extras.remove(primary)
            result.append(MergedDevice(host: primary,
                                       additionalHosts: extras.sorted(by: Self.ipLess),
                                       evidence: combined,
                                       displayName: displayName(of: combined, fallback: primary),
                                       model: model(of: combined),
                                       mac: combined.mac,
                                       bestPort: bestPort(of: combined)))
        }

        return result.sorted { lhs, rhs in
            let l = NetworkDiscovery.ipv4Value(lhs.host) ?? 0
            let r = NetworkDiscovery.ipv4Value(rhs.host) ?? 0
            if l != r { return l < r }
            return lhs.host < rhs.host
        }
    }

    static func displayName(of evidence: DeviceEvidence, fallback: String) -> String {
        if let name = evidence.synology?.serverName, !name.isEmpty { return name }
        if let name = evidence.ssdp?.friendlyName, !name.isEmpty { return name }
        let names = evidence.hostnames.filter { !$0.isEmpty }

        if let named = names.filter({ !$0.hasSuffix(".local") }).sorted().first { return named }
        if let named = names.sorted().first { return named }
        return fallback
    }

    static func model(of evidence: DeviceEvidence) -> String? {
        if let model = evidence.synology?.model, !model.isEmpty { return model }
        if let model = evidence.ssdp?.modelName, !model.isEmpty { return model }
        return evidence.models.first { !$0.isEmpty }
    }

    static func bestPort(of evidence: DeviceEvidence) -> Int {
        var candidates = evidence.openPorts
        if let https = evidence.synology?.dsmHTTPSPort { candidates.insert(https) }
        if let http = evidence.synology?.dsmHTTPPort { candidates.insert(http) }
        return candidates.min { NetworkDiscovery.portRank($0) < NetworkDiscovery.portRank($1) } ?? 0
    }

    static func ipLess(_ lhs: String, _ rhs: String) -> Bool {
        let l = NetworkDiscovery.ipv4Value(lhs) ?? 0
        let r = NetworkDiscovery.ipv4Value(rhs) ?? 0
        if l != r { return l < r }
        return lhs < rhs
    }

    static func normalizeKey(_ raw: String) -> String? {
        let filtered = raw.lowercased().filter { $0.isLetter || $0.isNumber }
        return filtered.isEmpty ? nil : filtered
    }
}
