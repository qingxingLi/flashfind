import Foundation
import FlashFindCore

@MainActor
final class DevicePresenceProbe {
    static let shared = DevicePresenceProbe()

    private var lastProbeAt: [String: Date] = [:]

    private let requestTimeout: TimeInterval = 3

    private init() {}

    func shouldProbe(config: NASSourceConfig, ready: Bool, now: Date = Date()) -> Bool {
        DeviceReachability.shouldProbe(ready: ready,
                                       enabled: config.enabled,
                                       isConnectConfigured: config.isConnectConfigured,
                                       lastProbeAt: lastProbeAt[config.id],
                                       now: now)
    }

    func probe(config: NASSourceConfig) async -> DeviceReachability.Evidence {
        guard let url = DeviceReachability.probeURL(
            scheme: config.usesPlainHTTP ? "http" : "https",
            host: config.hostName,
            port: config.effectivePort,
            basePath: config.effectiveBasePath,
            isSynology: config.vendor == .synology) else { return .unknown }
        lastProbeAt[config.id] = Date()

        let delegate = ServerTrustDelegate()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = requestTimeout
        configuration.timeoutIntervalForResource = requestTimeout + 1
        configuration.requestCachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        let session = URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        var request = URLRequest(url: url)
        request.timeoutInterval = requestTimeout
        request.cachePolicy = .reloadIgnoringLocalAndRemoteCacheData
        request.httpMethod = "GET"

        do {
            let (_, response) = try await session.data(for: request)
            let status = (response as? HTTPURLResponse)?.statusCode
            return DeviceReachability.evidence(statusCode: status, transportErrorCode: nil)
        } catch {
            let code = (error as? URLError)?.code.rawValue
            return DeviceReachability.evidence(statusCode: nil, transportErrorCode: code)
        }
    }

    private final class ServerTrustDelegate: NSObject, URLSessionDelegate {
        func urlSession(_ session: URLSession,
                        didReceive challenge: URLAuthenticationChallenge,
                        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
            guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
                  let serverTrust = challenge.protectionSpace.serverTrust else {
                completionHandler(.performDefaultHandling, nil)
                return
            }
            completionHandler(.useCredential, URLCredential(trust: serverTrust))
        }
    }
}
