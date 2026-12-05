#if DEBUG

import AppKit

@MainActor
enum PreviewInteractionValidation {
    static func run(panel: NSPanel, model: AppModel) {
        guard AppEnvironment.isPreview else { return }
        Task { @MainActor in
            let originalQuery = model.query
            var checks: [String: Bool] = [:]
            @MainActor func key(_ code: UInt16, modifiers: NSEvent.ModifierFlags = [], characters: String = "") {
                if let event = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: modifiers,
                                               timestamp: ProcessInfo.processInfo.systemUptime,
                                               windowNumber: panel.windowNumber, context: nil,
                                               characters: characters, charactersIgnoringModifiers: characters,
                                               isARepeat: false, keyCode: code) {
                    NSApplication.shared.postEvent(event, atStart: false)
                }
            }
            func settle() async { try? await Task.sleep(nanoseconds: 200_000_000) }
            key(125); await settle()
            checks["down_selects_second"] = model.selected == "preview-2"
            key(126); await settle()
            checks["up_selects_first"] = model.selected == "preview-1"
            let editor = panel.firstResponder as? NSTextView
            editor?.setSelectedRange(NSRange(location: 0, length: 0))
            key(0, modifiers: .command, characters: "a"); await settle()
            checks["command_a_uses_native_editor"] = editor?.selectedRange().length == originalQuery.utf16.count
            key(36); await settle()
            checks["return_reaches_isolated_open"] = model.status == "UI 预览 · 文件操作已隔离"
            key(53); await settle()
            checks["escape_hides_panel"] = !panel.isVisible
            NotificationCenter.default.post(name: .showFlashFind2, object: nil)
            await settle()
            checks["reopen_restores_query_selection"] = panel.isVisible && model.query == originalQuery && model.selected == "preview-1"
            model.query = ""; model.changedQuery()
            try? await Task.sleep(nanoseconds: 400_000_000)
            checks["clearing_collapses_to_search_row"] = abs(panel.frame.height - SearchLayout.searchHeight) < 1 && model.results.isEmpty
            let record: [String: Any] = ["scope": "isolated UI fixture events; not NAS functionality", "checks": checks]
            if let data = try? JSONSerialization.data(withJSONObject: record, options: [.prettyPrinted, .sortedKeys]) {
                let url = Bundle.main.bundleURL.deletingLastPathComponent().appendingPathComponent("Evidence/keyboard-validation.json")
                try? data.write(to: url, options: .atomic)
            }
        }
    }
}

#endif
