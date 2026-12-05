import Foundation

public enum DraftSession {

    case none

    case wizard(NASSearchProvider)

    case borrowed(NASSearchProvider)

    public var provider: NASSearchProvider? {
        switch self {
        case .none: return nil
        case .wizard(let provider), .borrowed(let provider): return provider
        }
    }

    public var canEditScopes: Bool {
        switch self {
        case .none: return false
        case .wizard, .borrowed: return true
        }
    }

    public var disconnectsOnTeardown: Bool {
        if case .wizard = self { return true }
        return false
    }

    public var isBorrowed: Bool {
        if case .borrowed = self { return true }
        return false
    }

    @MainActor
    public func bindScopesForCommit(_ scopes: [String]) async -> String? {
        guard let provider else { return nil }

        await provider.drainTeardown()
        await provider.drainScopeMutations()

        guard !scopes.isEmpty else { return nil }
        guard Set(scopes) != Set(provider.config.scopes) else { return nil }
        do {
            guard try await provider.selectScopes(scopes) else {
                return "所选位置没有通过共享准入校验，配置没有保存。请重新勾选搜索位置后再保存。"
            }
            return nil
        } catch {
            return "所选位置没能生效，配置没有保存：" + OpenFailureText.describe(error)
        }
    }

    @MainActor
    public func release(persistedScopes: [String], ticket: Int? = nil) async -> String? {
        switch self {
        case .none:
            return nil
        case .wizard(let provider):

            await provider.drainScopeMutations()
            await provider.disconnect()
            return nil
        case .borrowed(let provider):

            let owned = ticket ?? provider.beginScopeTeardown()
            await provider.drainScopeMutations()

            guard !provider.hasScopeMutationNewer(than: owned) else { return nil }
            let current = Set(provider.config.scopes)
            guard current != Set(persistedScopes) else { return nil }
            do {
                guard try await provider.selectScopes(persistedScopes) else {
                    return "编辑已取消，但搜索位置没能恢复（核心没有确认），请对这台来源重新连接一次。"
                }
                return nil
            } catch {
                return "编辑已取消，但搜索位置没能恢复，请对这台来源重新连接一次。"
            }
        }
    }
}
