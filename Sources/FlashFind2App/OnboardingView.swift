import AppKit
import SwiftUI
import FlashFindCore

struct OnboardingView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var controller: OnboardingController

    var body: some View {
        VStack(spacing: 0) {
            page
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            Divider()
            footer
        }
        .frame(width: 720, height: 520)
        .background(Color(nsColor: .windowBackgroundColor))
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            controller.noteAppBecameActive()
        }
        .onChange(of: controller.step) { newStep in
            guard newStep == .tour else { return }
            OnboardingWindow.shared.playTourIfNeeded(model: model, controller: controller)
        }
    }

    @ViewBuilder private var page: some View {
        switch controller.step {
        case .welcome:
            WelcomeStep()
        case .shortcut:
            ShortcutStep(model: model, controller: controller)
        case .tour:
            TourStep()
        case .permissions:
            PermissionStep(revision: controller.activationRevision)
        case .localScope:
            LocalScopeStep(model: model, satisfied: controller.currentStepSatisfied)
        case .network:
            NetworkStep(model: model, satisfied: controller.currentStepSatisfied)
        case .finish:
            FinishStep(lines: controller.summary)
        }
    }


    private var skipTitle: String? {
        guard controller.step.canSkip else { return nil }
        switch controller.step {
        case .welcome: return "稍后设置"
        case .shortcut: return "跳过这一步"
        case .network: return "暂不添加"
        default: return "稍后"
        }
    }

    private var primaryTitle: String {
        switch controller.step {
        case .welcome: return "开始"
        case .shortcut: return "知道了，下一步"
        case .finish: return "完成"
        default: return "继续"
        }
    }

    private var footer: some View {
        HStack(spacing: 10) {
            HStack(spacing: 6) {
                ForEach(OnboardingStep.allCases) { step in
                    Circle()
                        .fill(step == controller.step ? Color.accentColor : Color(nsColor: .tertiaryLabelColor))
                        .frame(width: 7, height: 7)
                }
            }
            .accessibilityIdentifier("onboarding-progress")

            Spacer(minLength: 16)

            if controller.step.previous != nil {
                FFSecondaryButton("上一步") { controller.goBack() }
                    .accessibilityIdentifier("onboarding-back")
            }
            if let skipTitle {
                FFSecondaryButton(skipTitle) { controller.advance() }
                    .accessibilityIdentifier("onboarding-skip")
            }
            FFPrimaryButton(primaryTitle) { primaryAction() }
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("onboarding-primary")
        }
        .padding(.horizontal, 24).padding(.vertical, 16)
    }

    private func primaryAction() {
        guard controller.step == .finish else { controller.advance(); return }
        controller.finish()
        let handedOff = TrialHandoff.openInstalledAppIfNeeded()
        OnboardingWindow.shared.close()
        if handedOff { return }
        NSApp.activate(ignoringOtherApps: true)
    }
}

enum TrialHandoff {
    static private(set) var isHandingOff = false

    static func openInstalledAppIfNeeded() -> Bool {
        let bundleID = AppIdentity.handoffBundleID(isTrial: AppIdentity.isTrial)
        guard let installed = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID),
              installed != Bundle.main.bundleURL else { return false }
        isHandingOff = true
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: installed, configuration: configuration) { app, error in
            Task { @MainActor in
                if app != nil, error == nil {
                    NSApp.terminate(nil)
                } else {
                    TrialHandoff.isHandingOff = false
                }
            }
        }
        return true
    }
}

private struct TourStep: View {
    var body: some View {
        OnboardingPage(step: .tour) {
            VStack(alignment: .leading, spacing: 12) {
                Text("演示马上开始……")
                    .font(.system(size: 15))
                Text("会在真实的搜索窗上演一遍：输入、空格预览、筛选、钉住。演完自动回到设置。")
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
            }
        }
    }
}

private struct OnboardingPage<Content: View>: View {
    let step: OnboardingStep
    var subtitle: String?
    var satisfied = false
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack(alignment: .top, spacing: 14) {
                Image(systemName: step.symbol)
                    .font(.system(size: 24, weight: .regular))
                    .foregroundStyle(.secondary)
                    .frame(width: 32, height: 30, alignment: .center)
                VStack(alignment: .leading, spacing: 4) {
                    Text(step.title).font(.system(size: 20, weight: .semibold))
                    if let subtitle {
                        Text(subtitle)
                            .font(.callout).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                Spacer(minLength: 8)
                if satisfied {
                    Label("已完成", systemImage: "checkmark.circle.fill")
                        .font(.callout).foregroundStyle(.green)
                        .accessibilityIdentifier("onboarding-step-done")
                }
            }
            ScrollView {
                content().frame(maxWidth: .infinity, alignment: .leading)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 30).padding(.top, 34).padding(.bottom, 20)
    }
}


private struct WelcomeStep: View {
    var body: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 0)
            Image(systemName: "magnifyingglass")
                .font(.system(size: 54, weight: .light))
                .foregroundStyle(Color.accentColor)
            Text(OnboardingStep.welcome.title)
                .font(.system(size: 24, weight: .semibold)).padding(.top, 24)
            Text("快速找到这台 Mac、网络存储里的文件与应用。")
                .font(.body).foregroundStyle(.secondary).padding(.top, 10)
            Text("一个搜索框，搜索 Mac、NAS 与应用")
                .font(.callout).foregroundStyle(.tertiary).padding(.top, 26)
            Spacer(minLength: 0)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}


private struct ShortcutStep: View {
    @ObservedObject var model: AppModel
    @ObservedObject var controller: OnboardingController

    var body: some View {
        OnboardingPage(step: .shortcut,
                       subtitle: "无论正在使用哪个应用，都可以按这个快捷键打开闪寻。",
                       satisfied: controller.currentStepSatisfied) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 14) {
                    Text("打开闪寻").font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Text(model.globalShortcut.displayName)
                        .font(.system(.title3, design: .rounded))
                        .monospacedDigit()
                        .padding(.horizontal, 18).padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color(nsColor: .textBackgroundColor)))
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color(nsColor: .separatorColor)))
                        .accessibilityIdentifier("onboarding-shortcut-display")
                }

                Text("导览结束后这个快捷键就能用；以后也可以在菜单栏的「设置…」里修改。")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("onboarding-shortcut-hint")

                if let failure = failureMessage {
                    Label(failure, systemImage: "info.circle")
                        .font(.callout).foregroundStyle(.orange)
                        .fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("onboarding-shortcut-failure")
                }
            }
        }
    }

    private var failureMessage: String? {
        if model.shortcutRegistrationRefused { return OnboardingShortcutText.conflict }
        if !model.shortcutAvailable, !model.shortcutStatus.isEmpty { return model.shortcutStatus }
        return nil
    }
}


private struct PermissionStep: View {
    let revision: Int

    private var granted: Bool { FullDiskAccess.isGranted }

    var body: some View {
        OnboardingPage(step: .permissions,
                       subtitle: "闪寻需要「完全磁盘访问」才能搜索桌面、文稿这类受保护的位置。",
                       satisfied: granted) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(spacing: 10) {
                    Image(systemName: granted ? "checkmark.circle.fill" : "circle")
                        .foregroundStyle(granted ? Color.green : Color.secondary)
                    Text("完全磁盘访问").font(.callout)
                    Text(granted ? "已开启" : "尚未开启")
                        .font(.callout).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    if !granted {
                        Button("打开系统设置") { FullDiskAccess.openSettings() }
                            .controlSize(.large)
                            .accessibilityIdentifier("onboarding-open-fda")
                    }
                }
                .id(revision)

                if !granted {
                    Text("打开之后回到闪寻，这里会自己变成「已开启」——不用回来点什么确认。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("不开也能继续：只是桌面、文稿这些受保护的位置可能搜不到。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }
}


private struct LocalScopeStep: View {
    @ObservedObject var model: AppModel
    let satisfied: Bool
    @State private var choice: LocalScopeChoice = .wholeMac

    var body: some View {
        OnboardingPage(step: .localScope,
                       subtitle: "默认搜整台 Mac，多数人不需要改。",
                       satisfied: satisfied) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(LocalScopeChoice.allCases) { item in
                    Button { apply(item) } label: {
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: item == choice ? "largecircle.fill.circle" : "circle")
                                .foregroundStyle(item == choice ? Color.accentColor : Color.secondary)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.callout)
                                if let detail = item.detail {
                                    Text(detail).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer(minLength: 0)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("onboarding-local-" + item.rawValue)
                }

                if choice == .selectedFolders {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(model.localFolders, id: \.path) { folder in
                            HStack(spacing: 8) {
                                Image(systemName: "folder").foregroundStyle(.secondary)
                                Text(folder.path).font(.callout)
                                    .lineLimit(1).truncationMode(.middle)
                                Spacer(minLength: 8)
                                Button { model.removeLocalFolder(folder) } label: {
                                    Image(systemName: "minus.circle")
                                }
                                .buttonStyle(.borderless)
                                .help("从搜索范围里移除")
                            }
                        }
                        Button("添加文件夹…") { model.addLocalFolder() }
                            .accessibilityIdentifier("onboarding-local-add-folder")
                    }
                    .padding(.leading, 24)
                }

                if !model.localSearchAvailabilityMessage.isEmpty {
                    Label(model.localSearchAvailabilityMessage, systemImage: "info.circle")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .onAppear { syncFromModel(); model.refreshLocalSearchAvailability() }
        .onChange(of: model.localSearchMode) { _ in syncFromModel() }
        .onChange(of: model.localEnabled) { _ in syncFromModel() }
    }

    private func syncFromModel() {
        choice = LocalScopeChoice.resolve(localEnabled: model.localEnabled, mode: model.localSearchMode)
    }

    private func apply(_ item: LocalScopeChoice) {
        choice = item
        model.localEnabled = item.enabled
        if item.enabled { model.setLocalSearchMode(item.mode) } else { model.localSettingsChanged() }
    }
}


private struct NetworkStep: View {
    @ObservedObject var model: AppModel
    let satisfied: Bool

    private var added: [NASSourceConfig] { model.nasSources.filter { !$0.hostName.isEmpty } }
    private var incomplete: [NASSourceConfig] { added.filter { $0.scopes.isEmpty } }

    var body: some View {
        OnboardingPage(step: .network,
                       subtitle: "闪寻也可以搜索 NAS 和其他网络文件。没有的话直接跳过，以后随时能加。",
                       satisfied: satisfied) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(added) { source in
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: source.scopes.isEmpty ? "circle.dashed" : "checkmark.circle.fill")
                            .foregroundStyle(source.scopes.isEmpty ? Color.secondary : Color.green)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(source.displayName) 已添加").font(.callout)
                            let locations = source.scopes.map(NASSourceRowModel.scopeDisplayName)
                            Text(locations.isEmpty ? "还没有选择搜索位置"
                                                   : "搜索位置：" + locations.joined(separator: "、"))
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                    }
                }

                Button {
                    model.addSource()
                    NSApp.activate(ignoringOtherApps: true)
                    NASWizardWindow.shared.show(model: model)
                } label: {
                    Label(added.isEmpty ? "添加网络存储…" : "再添加一个…", systemImage: "plus")
                }
                .controlSize(.large)
                .accessibilityIdentifier("onboarding-add-source")

                if !incomplete.isEmpty {
                    Text("还没选搜索位置的存储不会出现在搜索结果里。")
                        .font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }

                Text("不知道地址？添加时点「附近的设备」查找；也可以直接输入地址。")
                    .font(.caption).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}


private struct FinishStep: View {
    let lines: [OnboardingSummaryLine]

    var body: some View {
        OnboardingPage(step: .finish, subtitle: "随时可以在菜单栏的「设置…」里改。") {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(lines, id: \.title) { line in
                    HStack(alignment: .firstTextBaseline, spacing: 12) {
                        Image(systemName: line.done ? "checkmark.circle.fill" : "circle.dashed")
                            .foregroundStyle(line.done ? Color.green : Color.secondary)
                        Text(line.title).font(.callout).frame(width: 68, alignment: .leading)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(line.value).font(.callout)
                            if let detail = line.detail {
                                Text(detail).font(.caption).foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                        Spacer(minLength: 0)
                    }
                }
            }
        }
    }
}
