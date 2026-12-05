import Foundation

public final class SourceExecutionHandle: @unchecked Sendable {

    private let providerRef: any SearchProvider
    private let schedulerRef: SearchScheduler

    public init(provider: any SearchProvider, scheduler: SearchScheduler) {
        self.providerRef = provider
        self.schedulerRef = scheduler
    }

    @MainActor public var provider: any SearchProvider { providerRef }

    @MainActor public var scheduler: SearchScheduler { schedulerRef }

    @MainActor public var sourceID: String { providerRef.source.id }

    @MainActor
    public func metadata(canonicalRelativePath: String) async -> MetadataOutcome {
        guard let provider = providerRef as? (any PathMetadataProviding) else {
            return .unsupported
        }
        return await provider.metadata(canonicalRelativePath: canonicalRelativePath)
    }
}
