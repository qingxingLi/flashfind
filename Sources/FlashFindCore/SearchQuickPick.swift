import Foundation

public struct SearchQuickPickSettings: Equatable, Sendable {

    public static let storageKey = "ff2.searchQuickPick.v1"

    public static let version = 1

    static let orderLimit = 200

    private var orderTable: [SearchCommandKind: [String]]

    private var hiddenTable: [SearchCommandKind: Set<String>]

    public init(order: [SearchCommandKind: [String]] = [:],
                hidden: [SearchCommandKind: Set<String>] = [:]) {
        orderTable = order.mapValues { Self.sanitize(order: $0) }
        hiddenTable = hidden
    }

    public static let empty = SearchQuickPickSettings()

    public func order(for kind: SearchCommandKind) -> [String] { orderTable[kind] ?? [] }

    public func hiddenIDs(for kind: SearchCommandKind) -> Set<String> {
        hiddenTable[kind] ?? []
    }

    public func hasCustomization(for kind: SearchCommandKind) -> Bool {
        !order(for: kind).isEmpty || !hiddenIDs(for: kind).isEmpty
    }

    public mutating func move(_ kind: SearchCommandKind, from: Int, to: Int,
                              among items: [SearchCommandItem]) {
        var ids = baseOrder(kind, among: items)
        guard ids.indices.contains(from) else { return }
        let moved = ids.remove(at: from)
        let target = min(max(to, 0), ids.count)
        ids.insert(moved, at: target)
        orderTable[kind] = ids
    }

    @discardableResult
    public mutating func hide(_ id: String, kind: SearchCommandKind,
                              among items: [SearchCommandItem]) -> Bool {
        guard id != SearchCommandCatalog.settingsItemID,
              items.contains(where: { $0.id == id }) else { return false }
        var ids = baseOrder(kind, among: items)
        guard let index = ids.firstIndex(of: id) else { return false }
        ids.remove(at: index)
        orderTable[kind] = ids
        var hidden = hiddenIDs(for: kind)
        hidden.insert(id)
        setHidden(hidden, for: kind)
        return true
    }

    @discardableResult
    public mutating func replace(_ id: String, with newID: String, kind: SearchCommandKind,
                                 among items: [SearchCommandItem]) -> Bool {
        guard id != newID, !newID.isEmpty,
              id != SearchCommandCatalog.settingsItemID,
              newID != SearchCommandCatalog.settingsItemID else { return false }
        var ids = baseOrder(kind, among: items)
        guard ids.contains(id) else { return false }
        ids.removeAll { $0 == newID }
        guard let index = ids.firstIndex(of: id) else { return false }
        ids[index] = newID
        orderTable[kind] = ids
        var hidden = hiddenIDs(for: kind)
        hidden.insert(id)
        hidden.remove(newID)
        setHidden(hidden, for: kind)
        return true
    }

    public mutating func reset(_ kind: SearchCommandKind) {
        orderTable[kind] = nil
        hiddenTable[kind] = nil
    }

    private func baseOrder(_ kind: SearchCommandKind, among items: [SearchCommandItem]) -> [String] {
        let body = items.map(\.id).filter { $0 != SearchCommandCatalog.settingsItemID }
        let existing = order(for: kind)
        guard !existing.isEmpty else { return body }
        let present = Set(body)
        var out = existing.filter { present.contains($0) }
        let known = Set(out)
        for id in body where !known.contains(id) { out.append(id) }
        return out
    }

    private mutating func setHidden(_ ids: Set<String>, for kind: SearchCommandKind) {
        if ids.isEmpty { hiddenTable[kind] = nil } else { hiddenTable[kind] = ids }
    }

    private struct Stored: Codable {
        var v: Int
        var order: [String: [String]]
        var keys: [String: [String: Int]]?
        var hidden: [String: [String]]?
    }

    public static func load(from preferences: ClientPreferences) -> SearchQuickPickSettings {
        guard let data = preferences.data(forKey: storageKey),
              let stored = try? JSONDecoder().decode(Stored.self, from: data),
              stored.v == version else { return .empty }
        var result = SearchQuickPickSettings()
        for (raw, ids) in stored.order {
            guard let kind = SearchCommandKind(rawValue: raw) else { continue }
            let cleaned = sanitize(order: ids)
            if !cleaned.isEmpty { result.orderTable[kind] = cleaned }
        }
        for (raw, ids) in stored.hidden ?? [:] {
            guard let kind = SearchCommandKind(rawValue: raw) else { continue }

            let cleaned = sanitize(order: ids).filter { $0 != SearchCommandCatalog.settingsItemID }
            if !cleaned.isEmpty { result.hiddenTable[kind] = Set(cleaned) }
        }
        return result
    }

    public func save(to preferences: ClientPreferences) {
        var orderByKind: [String: [String]] = [:]
        for kind in SearchCommandKind.allCases {
            let ids = order(for: kind)
            if !ids.isEmpty { orderByKind[kind.rawValue] = ids }
        }
        var hiddenByKind: [String: [String]] = [:]
        for kind in SearchCommandKind.allCases {
            let ids = hiddenIDs(for: kind)

            if !ids.isEmpty { hiddenByKind[kind.rawValue] = ids.sorted() }
        }
        let stored = Stored(v: Self.version,
                            order: orderByKind,
                            keys: nil,
                            hidden: hiddenByKind.isEmpty ? nil : hiddenByKind)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        guard let data = try? encoder.encode(stored) else { return }
        preferences.set(data, forKey: Self.storageKey)
    }

    private static func sanitize(order ids: [String]) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for id in ids where !id.isEmpty {
            guard seen.insert(id).inserted else { continue }
            out.append(id)
            if out.count >= orderLimit { break }
        }
        return out
    }
}

public struct SearchQuickPickRow: Identifiable, Hashable, Sendable {
    public let item: SearchCommandItem

    public let key: Int?
    public var id: String { item.id }

    public init(item: SearchCommandItem, key: Int?) {
        self.item = item
        self.key = key
    }
}

extension SearchQuickPickSettings {

    public func rows(for kind: SearchCommandKind,
                     in items: [SearchCommandItem]) -> [SearchQuickPickRow] {
        let numbers = SearchCommandNumbering.keys(in: items)
        return zip(items, numbers).compactMap { item, number in
            guard item.id != SearchCommandCatalog.settingsItemID else { return nil }
            return SearchQuickPickRow(item: item, key: number)
        }
    }
}

public enum SearchCommandReplacement {
    public static func candidates(all: [SearchCommandItem], excluding id: String) -> [SearchCommandItem] {
        all.filter { $0.id != id && $0.id != SearchCommandCatalog.settingsItemID }
    }
}

public enum SearchCommandArrangement {

    public static func arrange(_ items: [SearchCommandItem],
                               order: [String],
                               hidden: Set<String> = []) -> [SearchCommandItem] {

        let kept = hidden.isEmpty ? items
            : items.filter { $0.id == SearchCommandCatalog.settingsItemID || !hidden.contains($0.id) }
        guard !order.isEmpty else { return kept }
        var rank: [String: Int] = [:]
        for (index, id) in order.enumerated() where rank[id] == nil { rank[id] = index }
        let settings = kept.filter { $0.id == SearchCommandCatalog.settingsItemID }
        let body = kept.filter { $0.id != SearchCommandCatalog.settingsItemID }
        let sorted = body.enumerated().sorted { lhs, rhs in
            let left = rank[lhs.element.id] ?? Int.max
            let right = rank[rhs.element.id] ?? Int.max

            return left == right ? lhs.offset < rhs.offset : left < right
        }.map(\.element)
        return sorted + settings
    }
}
