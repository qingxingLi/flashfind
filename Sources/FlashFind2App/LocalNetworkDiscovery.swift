import Foundation
import Network
import FlashFindCore

@MainActor
final class LocalNetworkDiscovery: NSObject, ObservableObject {

    @Published private(set) var devices: [DiscoveredDevice] = []
    @Published private(set) var isScanning = false

    @Published private(set) var statusMessage = ""

    private var browsers: [NetServiceBrowser] = []
    private var pendingServices: [NetService] = []
    private var existingSources: [NASSourceConfig] = []

    private var didScanSubnet = false

    private var scanTask: Task<Void, Never>?

    private var bonjourEvidence: [String: DeviceEvidence] = [:]

    private var arpEvidence: [DeviceEvidence] = []

    private var synologyEvidence: [DeviceEvidence] = []

    private var ssdpEvidence: [DeviceEvidence] = []

    private var probeEvidence: [String: DeviceEvidence] = [:]

    private var onlineHosts: [String] = []

    func start(existing: [NASSourceConfig]) {
        existingSources = existing
        guard !isScanning else { return }
        isScanning = true
        statusMessage = "正在查找附近的设备…"
        bonjourEvidence.removeAll()
        arpEvidence.removeAll()
        synologyEvidence.removeAll()
        ssdpEvidence.removeAll()
        probeEvidence.removeAll()
        onlineHosts.removeAll()

        startBrowsing()

        guard !didScanSubnet else {
            finishScan(note: nil)
            return
        }
        didScanSubnet = true
        scanTask = Task { await runPipeline() }
    }

    func stop() {
        scanTask?.cancel()
        scanTask = nil
        browsers.forEach { $0.stop() }
        browsers.removeAll()
        pendingServices.forEach { $0.stop() }
        pendingServices.removeAll()
        isScanning = false
    }

    func rescan(existing: [NASSourceConfig]) {
        existingSources = existing
        didScanSubnet = false
        stop()
        start(existing: existing)
    }

    private func runPipeline() async {
        guard !Task.isCancelled else { return }

        let entries = await ARPTableReader.read()
        guard !Task.isCancelled else { return }
        arpEvidence = ARPTableReader.evidence(from: entries)
        onlineHosts = entries.map(\.address)
        publish()

        async let synology = SynologyDiscoveryClient.discover()
        async let ssdp = SSDPScanner.discover()
        synologyEvidence = await synology
        guard !Task.isCancelled else { return }
        publish()
        ssdpEvidence = await ssdp
        guard !Task.isCancelled else { return }
        publish()

        await probeOnlineHosts()

        guard !Task.isCancelled else { return }
        finishScan(note: nil)
    }

    private func finishScan(note: String?) {
        isScanning = false
        publish()
        if devices.isEmpty {
            statusMessage = note ?? "附近没有找到设备。可以手动填写地址。"
        } else {
            statusMessage = ""
        }
    }

    private func publish() {
        let all = Array(bonjourEvidence.values)
            + arpEvidence
            + synologyEvidence
            + ssdpEvidence
            + Array(probeEvidence.values)
        let merged = DeviceMerger.merge(all)
        devices = NetworkDiscovery.makeDevices(from: merged, existing: existingSources)
    }

    private func startBrowsing() {
        for type in NetworkDiscovery.browsedServiceTypes {
            let browser = NetServiceBrowser()
            browser.delegate = self
            browsers.append(browser)

            browser.searchForServices(ofType: type + ".", inDomain: "local.")
        }
    }

    private func probeOnlineHosts() async {
        var hosts = onlineHosts
        if hosts.isEmpty {
            guard let local = Self.localIPv4() else { return }
            hosts = NetworkDiscovery.subnetHosts(localAddress: local.address, netmask: local.netmask)
        }
        guard !hosts.isEmpty else { return }

        let ports = NetworkDiscovery.probePorts
        let concurrency = NetworkDiscovery.probeConcurrency

        await withTaskGroup(of: (String, Int)?.self) { group in
            var index = 0
            func addNext() {
                guard index < hosts.count else { return }
                let host = hosts[index]
                index += 1
                group.addTask {

                    for port in ports {
                        if await Self.probe(host: host, port: port) { return (host, port) }
                    }
                    return nil
                }
            }

            for _ in 0..<min(concurrency, hosts.count) { addNext() }
            for await hit in group {
                if Task.isCancelled {
                    group.cancelAll()
                    return
                }
                if let hit {
                    var item = probeEvidence[hit.0] ?? DeviceEvidence(host: hit.0, sources: [.tcpProbe])
                    item.openPorts.insert(hit.1)
                    probeEvidence[hit.0] = item

                    publish()
                }
                addNext()
            }
        }
    }

    private nonisolated static func probe(host: String, port: Int) async -> Bool {
        guard let nwPort = NWEndpoint.Port(rawValue: UInt16(port)) else { return false }
        return await withCheckedContinuation { (continuation: CheckedContinuation<Bool, Never>) in
            let connection = NWConnection(host: NWEndpoint.Host(host), port: nwPort, using: .tcp)
            let gate = ProbeGate(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready: gate.settle(true)
                case .failed, .cancelled: gate.settle(false)
                case .waiting: gate.settle(false)
                default: break
                }
            }
            connection.start(queue: .global(qos: .utility))
            DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + NetworkDiscovery.probeTimeout) {
                gate.settle(false)
                connection.cancel()
            }
        }
    }

    nonisolated static func localIPv4() -> (address: String, netmask: String)? {
        var head: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&head) == 0, let first = head else { return nil }
        defer { freeifaddrs(head) }

        for pointer in sequence(first: first, next: { $0.pointee.ifa_next }) {
            let flags = Int32(pointer.pointee.ifa_flags)
            guard flags & IFF_UP != 0, flags & IFF_LOOPBACK == 0 else { continue }
            guard let address = pointer.pointee.ifa_addr,
                  address.pointee.sa_family == UInt8(AF_INET) else { continue }

            let host = Self.numericHost(address)
            guard NetworkDiscovery.isPrivateIPv4(host) else { continue }

            var mask = ""
            if let netmask = pointer.pointee.ifa_netmask {
                mask = Self.numericHost(netmask)
            }
            return (host, mask)
        }
        return nil
    }

    private nonisolated static func numericHost(_ address: UnsafePointer<sockaddr>) -> String {
        var buffer = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = getnameinfo(address, socklen_t(address.pointee.sa_len),
                                 &buffer, socklen_t(buffer.count),
                                 nil, 0, NI_NUMERICHOST)
        guard status == 0 else { return "" }
        return String(cString: buffer)
    }
}

extension LocalNetworkDiscovery: NetServiceBrowserDelegate, NetServiceDelegate {

    nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService,
                                       moreComing: Bool) {

        Task { @MainActor in
            self.pendingServices.append(service)
            service.delegate = self
            service.resolve(withTimeout: 4)
        }
    }

    nonisolated func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        Task { @MainActor in

            if self.devices.isEmpty {
                self.statusMessage = "局域网查找没能启动。仍可手动填写地址。"
            }
        }
    }

    nonisolated func netServiceDidResolveAddress(_ sender: NetService) {

        let normalizedType = DeviceClassifier.normalize(sender.type)
        let model = Self.txtValue(sender.txtRecordData(), key: "model")
        var keys: [String] = []
        let resolvedIP = Self.firstIPv4(in: sender.addresses)
        if let ip = resolvedIP, !ip.isEmpty { keys.append(ip) }
        let hostName = Self.strippedHostName(sender.hostName ?? "")
        if !hostName.isEmpty, !keys.contains(hostName) { keys.append(hostName) }

        if !keys.isEmpty {
            Task { @MainActor in
                for host in keys {
                    var item = self.bonjourEvidence[host] ?? DeviceEvidence(host: host, sources: [.bonjour])
                    item.serviceTypes.insert(normalizedType)
                    if let model, !model.isEmpty { item.models.insert(model) }
                    self.bonjourEvidence[host] = item
                }
                self.publish()
            }
        }

        guard !NetworkDiscovery.browsedTypeOnlyServiceTypes.contains(normalizedType) else { return }

        Task { @MainActor in
            guard let port = Int(exactly: sender.port), port > 0 else { return }
            guard let host = resolvedIP ?? (hostName.isEmpty ? nil : hostName) else { return }
            var item = self.bonjourEvidence[host] ?? DeviceEvidence(host: host, sources: [.bonjour])
            if !sender.name.isEmpty { item.hostnames.insert(sender.name) }
            if !hostName.isEmpty { item.hostnames.insert(hostName) }

            item.openPorts.insert(Self.preferredPort(reported: port, serviceType: sender.type))
            self.bonjourEvidence[host] = item
            self.publish()
        }
    }

    nonisolated static func txtValue(_ record: Data?, key: String) -> String? {
        guard let record, !record.isEmpty else { return nil }
        let dictionary = NetService.dictionary(fromTXTRecord: record)
        guard let value = dictionary[key], !value.isEmpty else { return nil }
        return String(decoding: value, as: UTF8.self)
    }

    nonisolated func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {

    }

    nonisolated static func preferredPort(reported: Int, serviceType: String) -> Int {
        if NetworkDiscovery.vendorHint(forServiceType: serviceType) == .synology {
            return reported
        }
        return reported
    }

    nonisolated static func firstIPv4(in addresses: [Data]?) -> String? {
        guard let addresses else { return nil }
        for data in addresses {
            let host = data.withUnsafeBytes { raw -> String? in
                guard let base = raw.baseAddress else { return nil }
                let family = base.assumingMemoryBound(to: sockaddr.self).pointee.sa_family
                guard family == UInt8(AF_INET) else { return nil }
                return numericHost(base.assumingMemoryBound(to: sockaddr.self))
            }
            if let host, !host.isEmpty { return host }
        }
        return nil
    }

    nonisolated static func strippedHostName(_ name: String) -> String {
        name.hasSuffix(".") ? String(name.dropLast()) : name
    }
}

private final class ProbeGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<Bool, Never>?

    init(_ continuation: CheckedContinuation<Bool, Never>) {
        self.continuation = continuation
    }

    func settle(_ value: Bool) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}
