import Foundation
import FlashFindCore

enum SynologyDiscoveryClient {

    static let waitSeconds: TimeInterval = 2.5

    static func discover(wait: TimeInterval = waitSeconds) async -> [DeviceEvidence] {
        await Task.detached(priority: .utility) {
            Self.collect(wait: wait)
        }.value
    }

    private static func collect(wait: TimeInterval) -> [DeviceEvidence] {
        let port = UInt16(SynologyDiscoveryPacket.discoveryPort)
        let socketHandle = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard socketHandle >= 0 else { return [] }
        defer { close(socketHandle) }

        var yes: Int32 = 1
        setsockopt(socketHandle, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(socketHandle, SOL_SOCKET, SO_REUSEPORT, &yes, socklen_t(MemoryLayout<Int32>.size))
        setsockopt(socketHandle, SOL_SOCKET, SO_BROADCAST, &yes, socklen_t(MemoryLayout<Int32>.size))

        var local = sockaddr_in()
        local.sin_family = sa_family_t(AF_INET)
        local.sin_port = port.bigEndian
        local.sin_addr.s_addr = 0
        let bindOK = withUnsafePointer(to: &local) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(socketHandle, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard bindOK else { return [] }

        let query = SynologyDiscoveryPacket.buildQuery()
        for destination in broadcastDestinations() {
            query.withUnsafeBytes { raw in
                guard let base = raw.baseAddress else { return }
                var target = sockaddr_in()
                target.sin_family = sa_family_t(AF_INET)
                target.sin_port = port.bigEndian
                target.sin_addr.s_addr = inet_addr(destination)
                withUnsafePointer(to: &target) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        let sent = sendto(socketHandle, base, query.count, 0,
                                          $0, socklen_t(MemoryLayout<sockaddr_in>.size))
                        if sent < 0 {
                            AuthorityListener.stderrLog("synology discovery sendto failed: errno \(errno)")
                        }
                    }
                }
            }
        }

        var results: [DeviceEvidence] = []
        var seen: Set<String> = []
        let deadline = Date().addingTimeInterval(wait)
        var buffer = [UInt8](repeating: 0, count: 65535)

        while Date() < deadline {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { break }

            var poller = pollfd()
            poller.fd = socketHandle
            poller.events = Int16(POLLIN)
            guard poll(&poller, 1, Int32(remaining * 1000)) > 0 else { continue }

            var from = sockaddr_in()
            var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let read = withUnsafeMutablePointer(to: &from) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(socketHandle, &buffer, buffer.count, 0, $0, &fromLength)
                }
            }
            guard read > 0 else { continue }

            var addressPointer = from.sin_addr
            var addressBuffer = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
            guard inet_ntop(AF_INET, &addressPointer, &addressBuffer,
                            socklen_t(INET_ADDRSTRLEN)) != nil else { continue }
            let address = String(cString: addressBuffer)
            guard !address.isEmpty else { continue }
            let data = Data(buffer[0..<Int(read)])
            guard let response = SynologyDiscoveryPacket.parseResponse(data, responderAddress: address),
                  !seen.contains(address) else { continue }
            seen.insert(address)
            results.append(evidence(from: response, at: address))
        }
        return results
    }

    private static func broadcastDestinations() -> [String] {
        var destinations = ["255.255.255.255"]
        if let local = LocalNetworkDiscovery.localIPv4(),
           let value = NetworkDiscovery.ipv4Value(local.address),
           let mask = NetworkDiscovery.ipv4Value(local.netmask), mask != 0 {
            let directed = (value & mask) | ~mask
            let text = NetworkDiscovery.stringValue(directed)
            if text != "255.255.255.255" { destinations.append(text) }
        }
        return destinations
    }

    private static func evidence(from response: SynologyResponse, at address: String) -> DeviceEvidence {
        var item = DeviceEvidence(host: address, sources: [.synologyDiscovery])
        item.mac = response.mac
        if let name = response.serverName, !name.isEmpty { item.hostnames = [name] }
        if let model = response.model, !model.isEmpty { item.models = [model] }
        if let serial = response.serial, !serial.isEmpty { item.serials = [serial] }
        var ports: Set<Int> = []
        if let http = response.dsmHTTPPort { ports.insert(http) }
        if let https = response.dsmHTTPSPort { ports.insert(https) }
        item.openPorts = ports
        item.synology = response
        return item
    }
}
