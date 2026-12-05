import AppKit
import SwiftUI
import FlashFindCore

enum NativeMaterialView {
    static func makeView(hosting host: NSView) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .popover
        view.blendingMode = .behindWindow
        view.state = .active
        view.wantsLayer = true
        view.layer?.cornerRadius = SearchLayout.panelRadius
        view.layer?.masksToBounds = true
        let radius = SearchLayout.panelRadius
        let mask = NSImage(size: NSSize(width: radius * 2 + 1, height: radius * 2 + 1), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        mask.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        mask.resizingMode = .stretch
        view.maskImage = mask
        host.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(host)
        NSLayoutConstraint.activate([
            host.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            host.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            host.topAnchor.constraint(equalTo: view.topAnchor),
            host.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        return view
    }
}

struct WindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .followsWindowActiveState
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {}
}

enum SearchLayout {
    static let searchHeight: CGFloat = 64
    static let panelRadius: CGFloat = SearchModuleLayout.moduleRadius
    static let moduleGap: CGFloat = SearchModuleLayout.moduleGap
    static let fileIconSize: CGFloat = 28
    static let rowHeight: CGFloat = 56
    static let maximumVisibleRows = SearchModuleLayout.resultsVisibleRows
    static let openFailureBannerHeight: CGFloat = 76
}
