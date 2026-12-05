import Foundation

@MainActor public final class NASConnectionManager {
    public private(set) var providers: [String: NASSearchProvider] = [:]
    public private(set) var bridge: (any MyNASBridgeTransport)?
    public private(set) var stateDirectory: URL?

    public var onProvidersChanged: (([String: NASSearchProvider]) -> Void)?

    public var observeProtocol: (([String: Any]) -> Void)?

    public var onDiagnostic: (([String: Any]) -> Void)?

    public var credentialProvider: ((NASSourceConfig) -> NASAutoReconnect.Credential?)?

    private let makeBridge: @MainActor (URL, URL) -> any MyNASBridgeTransport

    public init(makeBridge: @escaping @MainActor (URL, URL) -> any MyNASBridgeTransport = {
        MyNASProcessBridge(executable: $0, stateDirectory: $1)
    }) {
        self.makeBridge = makeBridge
    }

    @discardableResult
    public func ensureBridge(resourceDirectory: URL) -> Bool {
        guard bridge == nil else { return true }
        let executable = resourceDirectory.appendingPathComponent("MyNAS/bin/mynas-core")
        guard FileManager.default.fileExists(atPath: executable.path) else { return false }

        var parent = resourceDirectory
        while parent.path != "/" && !FileManager.default.fileExists(
            atPath: parent.appendingPathComponent("README-目录说明.md").path) {
            parent.deleteLastPathComponent()
        }
        let state = parent.path != "/"
            ? parent.appendingPathComponent(".build/mynas-state/trust")
            : FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
                .appendingPathComponent("FlashFind2/MyNAS/trust")
        stateDirectory = state

        let created = makeBridge(executable, state)
        created.observeProtocol = { [weak self] message in self?.observeProtocol?(message) }
        bridge = created
        return true
    }

    public func rebuild(configs: [NASSourceConfig], queryBudgetMs: Int,
                        mountService: SMBMountService?) {
        guard let bridge else { return }
        var rebuilt: [String: NASSearchProvider] = [:]
        for source in configs where source.enabled {
            if let existing = providers[source.id], existing.config == source {
                rebuilt[source.id] = existing
            } else if let existing = providers[source.id], existing.config.hasSameConnection(as: source) {

                existing.updateDisplayName(source.name)
                rebuilt[source.id] = existing
            } else {
                if let previous = providers[source.id] { Task { await previous.disconnect() } }
                rebuilt[source.id] = makeProvider(bridge: bridge, config: source,
                                                  queryBudgetMs: queryBudgetMs, mountService: mountService)
            }
        }
        for (id, provider) in providers where rebuilt[id] == nil { Task { await provider.disconnect() } }
        providers = rebuilt
        onProvidersChanged?(rebuilt)
    }

    private func makeProvider(bridge: any MyNASBridgeTransport, config: NASSourceConfig,
                              queryBudgetMs: Int, mountService: SMBMountService?) -> NASSearchProvider {
        let provider = NASSearchProvider(bridge: bridge, config: config, port: config.port)
        provider.queryBudgetMs = queryBudgetMs
        provider.mountService = mountService
        attachAutoReconnect(provider)
        return provider
    }

    public func install(_ provider: NASSearchProvider) {
        providers[provider.config.id] = provider
        attachAutoReconnect(provider)
        onProvidersChanged?(providers)
    }

    public func provider(for sourceID: String) -> NASSearchProvider? { providers[sourceID] }

    public func resetCoreSource(_ sourceID: String) async {
        guard let bridge else { return }
        _ = try? await bridge.command("disconnect", sourceID: sourceID)
    }

    public func disconnectOne(_ id: String) async {
        guard let provider = providers[id] else { return }
        await provider.disconnect()
    }

    public func attachAutoReconnect(_ provider: NASSearchProvider) {
        provider.autoReconnect = { [weak self] target in await self?.autoReconnect(target) ?? false }
    }

    private func autoReconnect(_ provider: NASSearchProvider) async -> Bool {
        await NASAutoReconnect.recover(provider) { [weak self, weak provider] in
            guard let provider else { return nil }
            let lookup = self?.credentialProvider ?? Self.storedCredential
            return lookup(provider.config)
        } log: { [weak self, weak provider] detail in
            guard let provider else { return }
            self?.onDiagnostic?(["at": ISO8601DateFormatter().string(from: Date()),
                                  "event": "autoReconnect",
                                  "sourceID": provider.config.sourceID,
                                  "detail": detail])
        }
    }

    private static func storedCredential(_ config: NASSourceConfig) -> NASAutoReconnect.Credential? {

        guard let password = SecureStorage.read(account: config.credentialAccount,
                                               identity: config.credentialIdentity),
              !password.isEmpty else { return nil }
        return NASAutoReconnect.Credential(account: config.username, password: password)
    }
}
