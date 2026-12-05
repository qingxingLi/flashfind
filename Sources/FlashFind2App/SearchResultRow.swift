import AppKit
import SwiftUI
import UniformTypeIdentifiers
import FlashFindCore

@MainActor
private enum RowIconCache {
    private static let cache = NSCache<NSString, NSImage>()

    static func image(for result: SearchResult, isApp: Bool, kind: UTType) -> NSImage {
        let key: NSString
        if isApp, let url = result.localURL {
            key = ("app:" + url.path) as NSString
        } else {
            key = ("ut:" + kind.identifier) as NSString
        }
        if let hit = cache.object(forKey: key) { return hit }
        let image = isApp && result.localURL != nil
            ? NSWorkspace.shared.icon(forFile: result.localURL!.path)
            : NSWorkspace.shared.icon(for: kind)
        cache.setObject(image, forKey: key)
        return image
    }
}

struct SearchResultRow: View {
    let result: SearchResult
    var isSelected = false
    var showsFullPath = true

    var style: SearchGlassStyle = .legacy

    var isHovered = false

    var lensPosition: CGFloat = 0
    var lensRow: Int = 0
    var lensActive = false

    var lensPresence: Double = 0

    var ageText: String? = nil
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var colorScheme

    private var fileType: UTType { UTType(filenameExtension: (result.name as NSString).pathExtension) ?? .data }

    private var isApp: Bool { result.sourceID == SearchSource.apps.id }

    private var legacySelection: Bool { style == .legacy && isSelected }
    private var legacyHover: Bool { style == .legacy && isHovered && !isSelected }

    private var badge: String {
        if isApp { return SearchSource.apps.displayName }
        return result.sourceType == .local ? SearchSource.local.displayName
            : (result.connectionName ?? result.sourceName)
    }
    private var badgeSymbol: String {
        if isApp { return "app" }
        return result.sourceType == .local ? "desktopcomputer" : "externaldrive.connected.to.line.below"
    }

    private var rowIcon: NSImage {
        RowIconCache.image(for: result, isApp: isApp, kind: result.kind == "directory" ? .folder : fileType)
    }

    private var pathText: String {
        result.sourceType == .local ? (result.localURL?.path ?? result.relativePath) : result.relativePath
    }

    private var contentTag: some View {
        Text("内容")
            .ffFont(.sourceBadge)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 5).padding(.vertical, 1)
            .background(Capsule().fill(.secondary.opacity(0.14)))
            .fixedSize()
            .accessibilityLabel("内容命中")
            .help("文件名里没有关键词，是在文件内容里找到的")
    }

    @ViewBuilder private var nameLabel: some View {
        let text = Text(result.name).ffFont(.resultName)
            .lineLimit(1).truncationMode(.middle)
        if style == .glass {

            text.resultInk(position: lensPosition, row: lensRow,
                           presence: lensPresence, dark: colorScheme == .dark)
        } else {
            text.foregroundStyle(legacySelection ? Color.white : Color.primary)
        }
    }

    var body: some View {
        HStack(spacing: 12) {
            Image(nsImage: rowIcon)
                .resizable().scaledToFit()
                .frame(width: SearchLayout.fileIconSize, height: SearchLayout.fileIconSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    nameLabel
                    if result.matchedContentOnly { contentTag }
                }
                if showsFullPath {
                    Text(pathText).ffFont(.resultPath)
                        .foregroundStyle(legacySelection ? Color.white.opacity(0.75) : Color.secondary)
                        .lineLimit(1).truncationMode(.middle)
                }
            }
            .layoutPriority(1)

            .searchLensMagnification(position: lensPosition, row: lensRow, active: lensActive)
            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 1) {
                HStack(spacing: 4) {
                    Image(systemName: badgeSymbol).font(.system(size: 10))
                    Text(badge).ffFont(.sourceBadge)
                        .lineLimit(1).truncationMode(.middle)
                }
                .help("来源：\(badge)")
                .accessibilityLabel("来源 \(badge)")
                if let ageText {
                    Text(ageText)
                        .ffFont(.sourceBadge)
                        .lineLimit(1)
                        .monospacedDigit()
                        .help("最后修改：\(ageText)")
                        .accessibilityLabel("修改于 \(ageText)")
                }
            }
            .foregroundStyle(legacySelection ? Color.white.opacity(0.75) : Color.secondary)

            .frame(maxWidth: 140, alignment: .trailing)
            .layoutPriority(2)
        }

        .padding(.horizontal, 12)
        .frame(height: SearchLayout.rowHeight)
        .background {
            if legacySelection || legacyHover {

                RoundedRectangle(cornerRadius: SearchModuleLayout.rowLensRadius, style: .continuous)
                    .fill(legacySelection ? SearchLegacyHighlight.selection : SearchLegacyHighlight.hover)
                    .padding(.horizontal, SearchModuleLayout.rowLensInset)
                    .padding(.vertical, 2)
            }
        }
        .contentShape(Rectangle())
        .animation(reduceMotion ? nil : .easeOut(duration: 0.08), value: legacyHover)
        .help(pathText)
        .accessibilityElement(children: .combine)
    }
}
