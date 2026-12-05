import Foundation
import FlashFindCore

enum SSDPScanner {

    static let multicastAddress = "239.255.255.250"
    static let multicastPort: UInt16 = 1900

    static let waitSeconds: TimeInterval = 3.5

    static let descriptionTimeout: TimeInterval = 3

    static func discover(wait: TimeInterval = waitSeconds) async -> [DeviceEvidence] {
        let headers = await Task.detached(priority: .utility) {
            Self.search(wait: wait)
        }.value
        guard !headers.isEmpty else { return [] }

        var results: [DeviceEvidence] = []
        for hit in headers {
            let identity = await Self.identity(for: hit)
            results.append(evidence(from: identity, at: hit.address))
        }
        return results
    }


    private struct Hit {
        var address: String
        var server: String?
        var location: String?
    }

    private static func search(wait: TimeInterval) -> [Hit] {
        guard let local = LocalNetworkDiscovery.localIPv4() else { return [] }
        let handle = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard handle >= 0 else { return [] }
        defer { close(handle) }

        var yes: Int32 = 1
        setsockopt(handle, SOL_SOCKET, SO_REUSEADDR, &yes, socklen_t(MemoryLayout<Int32>.size))

        var bindAddress = sockaddr_in()
        bindAddress.sin_family = sa_family_t(AF_INET)
        bindAddress.sin_port = 0
        bindAddress.sin_addr.s_addr = 0
        let bindOK = withUnsafePointer(to: &bindAddress) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                bind(handle, $0, socklen_t(MemoryLayout<sockaddr_in>.size)) == 0
            }
        }
        guard bindOK else { return [] }

        var interfaceAddress = in_addr()
        inet_pton(AF_INET, local.address, &interfaceAddress)
        setsockopt(handle, IPPROTO_IP, IP_MULTICAST_IF, &interfaceAddress,
                   socklen_t(MemoryLayout<in_addr>.size))

        var query = "M-SEARCH * HTTP/1.1\r\n"
            + "HOST: \(multicastAddress):\(multicastPort)\r\n"
            + "MAN: \"ssdp:discover\"\r\n"
            + "MX: 2\r\n"
            + "ST: upnp:rootdevice\r\n"
            + "\r\n"
        var target = sockaddr_in()
        target.sin_family = sa_family_t(AF_INET)
        target.sin_port = multicastPort.bigEndian
        inet_pton(AF_INET, multicastAddress, &target.sin_addr)
        query.withUTF8 { raw in
            guard let base = raw.baseAddress else { return }
            withUnsafePointer(to: &target) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    _ = sendto(handle, base, raw.count, 0, $0,
                               socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }

        var hits: [String: Hit] = [:]
        let deadline = Date().addingTimeInterval(wait)
        var buffer = [UInt8](repeating: 0, count: 65535)

        while Date() < deadline {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else { break }
            var poller = pollfd()
            poller.fd = handle
            poller.events = Int16(POLLIN)
            guard poll(&poller, 1, Int32(remaining * 1000)) > 0 else { continue }

            var from = sockaddr_in()
            var fromLength = socklen_t(MemoryLayout<sockaddr_in>.size)
            let read = withUnsafeMutablePointer(to: &from) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(handle, &buffer, buffer.count, 0, $0, &fromLength)
                }
            }
            guard read > 0 else { continue }

            let address = String(cString: inet_ntoa(from.sin_addr))
            guard !address.isEmpty else { continue }
            let text = String(decoding: Data(buffer[0..<Int(read)]), as: UTF8.self)
            var hit = hits[address] ?? Hit(address: address)
            for line in text.split(separator: "\r\n").dropFirst() {
                guard let colon = line.firstIndex(of: ":") else { continue }
                let key = String(line[line.startIndex..<colon]).uppercased()
                let value = String(line[line.index(after: colon)...]).trimmingCharacters(in: .whitespaces)
                switch key {
                case "SERVER": hit.server = value
                case "LOCATION": hit.location = value
                default: break
                }
            }
            hits[address] = hit
        }
        return hits.values.sorted { $0.address < $1.address }
    }


    private static func identity(for hit: Hit) async -> SSDPIdentity {
        var identity = SSDPIdentity()
        identity.server = hit.server
        identity.location = hit.location
        guard let location = hit.location, let url = URL(string: location) else { return identity }

        var request = URLRequest(url: url)
        request.timeoutInterval = descriptionTimeout
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let xml = String(data: data, encoding: .utf8) else {
            return identity
        }
        let parsed = SSDPDescriptionParser.parse(xml)
        identity.manufacturer = parsed.manufacturer
        identity.modelName = parsed.modelName
        identity.modelDescription = parsed.modelDescription
        identity.friendlyName = parsed.friendlyName
        identity.serialNumber = parsed.serialNumber
        identity.deviceType = parsed.deviceType
        return identity
    }

    private static func evidence(from identity: SSDPIdentity, at address: String) -> DeviceEvidence {
        var item = DeviceEvidence(host: address, sources: [.ssdp])
        item.ssdp = identity
        if let name = identity.friendlyName, !name.isEmpty { item.hostnames = [name] }
        if let model = identity.modelName, !model.isEmpty { item.models = [model] }
        if let serial = identity.serialNumber, !serial.isEmpty { item.serials = [serial] }
        if let host = URL(string: identity.location ?? "")?.host,
           !host.isEmpty, host != address {
            item.additionalHosts = [host]
        }
        return item
    }
}
