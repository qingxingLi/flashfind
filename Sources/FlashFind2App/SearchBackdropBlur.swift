import AppKit
import SwiftUI
import FlashFindCore

struct SearchBackdropBlur: NSViewRepresentable {

    var material: NSVisualEffectView.Material = .popover

    var cornerRadius: CGFloat = SearchModuleLayout.moduleRadius

    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = material
        view.blendingMode = .behindWindow
        view.state = .active
        round(view)
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.material = material
        round(view)
    }

    private func round(_ view: NSVisualEffectView) {
        #if DEBUG

        if AppEnvironment.isPreview,
           ProcessInfo.processInfo.environment["FF_UI_BACKDROP_NO_ROUND"] == "1" {
            view.wantsLayer = true
            view.layer?.cornerRadius = 0
            view.layer?.masksToBounds = false

            NSLog("[backdrop] NO_ROUND 已生效（这层的圆角被故意关掉）")
            return
        }
        #endif
        view.wantsLayer = true
        view.layer?.cornerRadius = cornerRadius
        view.layer?.cornerCurve = .continuous
        view.layer?.masksToBounds = true
    }
}
