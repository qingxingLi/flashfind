import AppKit
import FlashFindCore

@MainActor
final class ShortcutController: ObservableObject {
    @Published private(set) var spec = GlobalShortcutSpec.default
    @Published private(set) var status = ""
    @Published private(set) var available = false
    @Published private(set) var isRecording = false
    @Published private(set) var registrationRefused = false

    private let preferences: any ClientPreferences
    private let storageKey = "ff2.globalShortcut.v1"
    private var registrar: ((GlobalShortcutSpec) -> String?)?
    private var monitor: Any?
    private var observers: [NSObjectProtocol] = []

    init(preferences: any ClientPreferences) {
        self.preferences = preferences
        if let data = preferences.data(forKey: storageKey) {
            if let saved = try? JSONDecoder().decode(GlobalShortcutSpec.self, from: data),
               saved.validationMessage == nil {
                spec = saved
            } else {
                status = "已保存的快捷键无效，暂用 ⌥Space；原数据保留，录制后可重新保存"
            }
        }
    }

    deinit {
        if let monitor { NSEvent.removeMonitor(monitor) }
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
    }

    func configureRegistrar(_ register: @escaping (GlobalShortcutSpec) -> String?) {
        registrar = register
        if let error = register(spec) {
            available = false
            registrationRefused = true
            status = error
        } else {
            available = true
            registrationRefused = false
            status = ""
        }
    }

    @discardableResult
    func apply(_ spec: GlobalShortcutSpec) -> Bool {
        if let error = spec.validationMessage {
            registrationRefused = false
            status = error
            return false
        }
        guard let register = registrar else {
            registrationRefused = false
            status = "全局快捷键尚未启用；仍可从菜单栏打开闪寻"
            return false
        }
        guard let data = try? JSONEncoder().encode(spec) else {
            registrationRefused = false
            status = "无法保存快捷键，原组合保留"
            return false
        }
        if let error = register(spec) {
            registrationRefused = true
            status = error
            return false
        }
        preferences.set(data, forKey: storageKey)
        self.spec = spec
        available = true
        registrationRefused = false
        cancelRecording()
        status = ""
        return true
    }

    @discardableResult
    func reset() -> Bool { apply(.default) }

    func beginRecording() {
        cancelRecording()
        guard let window = NSApplication.shared.keyWindow else {
            status = "请先打开设置，再录制快捷键"
            return
        }
        isRecording = true
        status = ""
        monitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self, weak window] (event: NSEvent) -> NSEvent? in
            guard let self, self.isRecording, let window else { return event }
            guard event.window === window, window.isKeyWindow else {
                self.cancelRecording()
                return event
            }
            guard (window.firstResponder as? NSTextView)?.hasMarkedText() != true else { return event }
            if event.keyCode == 53 {
                self.cancelRecording()
                return nil
            }
            _ = self.apply(GlobalShortcutSpec(keyCode: UInt32(event.keyCode),
                                              modifiers: GlobalShortcutSpec.modifiers(cocoaFlags: event.modifierFlags.rawValue)))
            return nil
        }
        for name in [NSWindow.didResignKeyNotification, NSWindow.willCloseNotification] {
            observers.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in
                Task { @MainActor in self?.cancelRecording() }
            })
        }
    }

    func cancelRecording() {
        if isRecording { status = "" }
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        isRecording = false
        for observer in observers { NotificationCenter.default.removeObserver(observer) }
        observers = []
    }
}
