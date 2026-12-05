import Foundation
import FlashFindCore

enum ARPTableReader {

    struct Entry: Equatable, Sendable {
        var address: String
        var mac: String
    }

    static func read() async -> [Entry] {
        await Task.detached(priority: .utility) {
            Self.entries()
        }.value
    }

    static func evidence(from entries: [Entry]) -> [DeviceEvidence] {
        entries.map { entry in
            var item = DeviceEvidence(host: entry.address, sources: [.arp])
            item.mac = entry.mac
            return item
        }
    }


    private static func entries() -> [Entry] {
        guard let output = runARP() else { return [] }
        var results: [Entry] = []
        var seen: Set<String> = []
        for line in output.split(separator: "\n") {
            guard let open = line.firstIndex(of: "("),
                  let close = line[open...].firstIndex(of: ")") else { continue }
            let address = String(line[line.index(after: open)..<close])
            guard let range = line.range(of: " at ") else { continue }
            let afterMAC = line[range.upperBound...]
            let mac = String(afterMAC.split(separator: " ").first ?? "")
            guard !address.isEmpty, !mac.isEmpty,
                  mac != "(incomplete)",
                  NetworkDiscovery.isPrivateIPv4(address),
                  !seen.contains(address) else { continue }
            seen.insert(address)
            results.append(Entry(address: address, mac: canonicalMAC(mac)))
        }
        return results.sorted { lhs, rhs in
            let l = NetworkDiscovery.ipv4Value(lhs.address) ?? 0
            let r = NetworkDiscovery.ipv4Value(rhs.address) ?? 0
            if l != r { return l < r }
            return lhs.address < rhs.address
        }
    }

    private static func runARP() -> String? {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/arp")
        process.arguments = ["-an"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do {
            try process.run()
        } catch {
            return nil
        }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8)
    }

    static func canonicalMAC(_ raw: String) -> String {
        let parts = raw.split(separator: ":").map(String.init)
        guard parts.allSatisfy({ $0.count <= 2 && !$0.isEmpty }) else { return raw.uppercased() }
        return parts.map { $0.count == 1 ? "0\($0)" : $0 }.joined(separator: ":").uppercased()
    }
}
