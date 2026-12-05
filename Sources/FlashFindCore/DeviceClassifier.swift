import Foundation

public enum DeviceKind: String, Sendable, CaseIterable {

    case nas

    case fileServer

    case computer

    case appliance

    case unknown

    public var shownInDefaultList: Bool {
        switch self {
        case .nas, .fileServer: return true
        case .computer, .appliance, .unknown: return false
        }
    }

    public var title: String {
        switch self {
        case .nas: return "NAS"
        case .fileServer: return "文件服务器"
        case .computer: return "电脑"
        case .appliance: return "外设"
        case .unknown: return "未知设备"
        }
    }
}

public struct Classification: Equatable, Sendable {
    public var kind: DeviceKind
    public var reason: String

    public init(kind: DeviceKind, reason: String) {
        self.kind = kind
        self.reason = reason
    }
}

public enum DeviceClassifier {

    public static func kind(fromModel model: String?) -> DeviceKind? {
        guard let raw = model?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        if isServerModel(raw) { return .nas }
        if isComputerModel(raw) { return .computer }
        return nil
    }

    public static func classify(model: String?, serviceTypes: Set<String>) -> DeviceKind {
        var evidence = DeviceEvidence(host: "")
        if let model, !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            evidence.models = [model]
        }
        evidence.serviceTypes = serviceTypes
        return classify(evidence).kind
    }

    public static func classify(_ evidence: DeviceEvidence) -> Classification {
        let types = Set(evidence.serviceTypes.map(Self.normalize))
        let models = evidence.models
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .sorted()

        if let synology = evidence.synology {
            let version = synology.dsmVersion.map { "（DSM \($0)）" } ?? ""
            return Classification(kind: .nas,
                                  reason: "Synology 发现协议：\(synology.model ?? "未知型号")\(version)")
        }

        if let nas = nasFromSSDP(evidence.ssdp) { return nas }

        let nasServices = types.intersection(nasServiceTypes)
        if !nasServices.isEmpty {
            return Classification(kind: .nas,
                                  reason: "mDNS NAS 服务：\(nasServices.sorted())")
        }

        if let model = models.first(where: { isServerModel($0) }) {
            return Classification(kind: .nas, reason: "型号 \(model)（服务器机型）")
        }

        if let model = models.first(where: { isComputerModel($0) }) {
            return Classification(kind: .computer, reason: "型号 \(model)（个人电脑）")
        }

        if let appliance = applianceFromSSDP(evidence.ssdp) { return appliance }

        let printerServices = types.intersection(printerServiceTypes)
        if !printerServices.isEmpty {
            return Classification(kind: .appliance,
                                  reason: "打印机服务：\(printerServices.sorted())")
        }

        let consumerServices = types.intersection(consumerServiceTypes)
        if !consumerServices.isEmpty {
            return Classification(kind: .computer,
                                  reason: "苹果消费电子服务：\(consumerServices.sorted())")
        }

        let fileServices = types.intersection(fileServiceTypes)
        if !fileServices.isEmpty {
            return Classification(kind: .fileServer,
                                  reason: "mDNS 文件服务：\(fileServices.sorted())")
        }

        if !evidence.openPorts.isEmpty {
            return Classification(kind: .unknown,
                                  reason: "仅 TCP 端口证据 \(evidence.openPorts.sorted())（端口证据不产生默认显示资格）")
        }
        if evidence.ssdp != nil {
            return Classification(kind: .unknown, reason: "SSDP 设备但未识别为 NAS")
        }
        if !evidence.sources.isEmpty {
            return Classification(kind: .unknown, reason: "无识别证据（来源：\(evidence.sources.map(\.rawValue).sorted())）")
        }
        return Classification(kind: .unknown, reason: "无识别证据")
    }

    static func nasFromSSDP(_ ssdp: SSDPIdentity?) -> Classification? {
        guard let ssdp else { return nil }
        let manufacturer = ssdp.manufacturer?.lowercased() ?? ""
        let description = ssdp.modelDescription?.lowercased() ?? ""
        guard manufacturer == "synology" || manufacturer == "qnap" || description.contains("nas") else {

            guard let hint = SSDPDescriptionParser.vendorHint(fromServerHeader: ssdp.server) else {
                return nil
            }
            return Classification(kind: .nas, reason: "SSDP SERVER：\(ssdp.server ?? "")（\(hint)）")
        }
        let parts = [ssdp.manufacturer, ssdp.modelName, ssdp.modelDescription]
            .compactMap { $0 }.filter { !$0.isEmpty }
        return Classification(kind: .nas, reason: "SSDP：\(parts.joined(separator: " "))")
    }

    static func applianceFromSSDP(_ ssdp: SSDPIdentity?) -> Classification? {
        guard let ssdp else { return nil }
        if ssdp.modelDescription?.lowercased().contains("renderer") == true {
            return Classification(kind: .appliance, reason: "SSDP MediaRenderer")
        }
        if let type = ssdp.deviceType?.lowercased(),
           type.contains("internetgatewaydevice") || type.contains("dial-multiscreen") {
            return Classification(kind: .appliance, reason: "SSDP \(type)")
        }
        return nil
    }

    static let nasServiceTypes: Set<String> = [
        "_synology-dsm._tcp",
        "_diskstation._tcp",
        "_synology._tcp",
        "_qnap._tcp",
    ]

    static let fileServiceTypes: Set<String> = [
        "_smb._tcp",
        "_webdav._tcp",
        "_webdavs._tcp",
        "_afpovertcp._tcp",
        "_ftp._tcp",
        "_sftp-ssh._tcp",
        "_nfs._tcp",
    ]

    static let serverModelHints: [String] = ["xserve", "rackmac"]

    static let computerModelHints: [String] = ["macbook", "macmini", "macpro", "imac", "mac"]

    static let printerServiceTypes: Set<String> = [
        "_ipp._tcp", "_ipps._tcp", "_printer._tcp", "_pdl-datastream._tcp",
        "_scanner._tcp", "_uscan._tcp",
    ]

    static let consumerServiceTypes: Set<String> = [
        "_airplay._tcp", "_raop._tcp", "_companion-link._tcp", "_remotepairing._tcp",
    ]

    public static func normalize(_ serviceType: String) -> String {
        var value = serviceType.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        while value.hasSuffix(".") { value.removeLast() }
        return value
    }

    static func isServerModel(_ model: String) -> Bool {
        let lowered = model.lowercased()
        if serverModelHints.contains(where: { lowered.hasPrefix($0) }) { return true }
        return lowered.hasSuffix("server")
    }

    static func isComputerModel(_ model: String) -> Bool {
        let lowered = model.lowercased()
        return computerModelHints.contains(where: { lowered.hasPrefix($0) })
    }
}
