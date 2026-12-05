import AppKit
import SwiftUI
import FlashFindCore

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @State private var pane: SettingsPane
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @Environment(\.colorScheme) private var colorScheme

    @State private var detailSourceID: String?

    init(model: AppModel, initialPage: SettingsPane = .search) {
        self.model = model
        _pane = State(initialValue: initialPage)
    }

    var body: some View {
        VStack(spacing: 0) {
            panePicker
            content
        }
        .background(SettingsBackdrop())
        .frame(minWidth: 520, idealWidth: 640, minHeight: 520, idealHeight: 620)
        .onChange(of: pane) { _ in
            detailSourceID = nil
        }
        .onAppear {
            model.refreshLaunchAtLogin()

            model.probeDevicePresence()

            model.refreshLocalSearchAvailability()

            #if DEBUG
            if AppEnvironment.isPreview,
               ProcessInfo.processInfo.environment["FF_UI_SOURCE_DETAIL"] == "1",
               let first = model.nasSources.first {
                detailSourceID = first.id
            }
            #endif
        }
    }

    private var panePicker: some View {
        SettingsPanePicker(selection: $pane)
            .fixedSize(horizontal: true, vertical: false)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity)
            .background(.clear)
            .overlay(alignment: .bottom) { Divider().opacity(0.35) }
    }

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical) {
                VStack(alignment: .leading, spacing: 22) { detail }
                    .padding(.horizontal, 24)
                    .padding(.top, 18)
                    .padding(.bottom, 26)
                    .frame(maxWidth: SettingsLayout.contentMaxWidth)
                    .frame(maxWidth: .infinity)
                    .id(SettingsLayout.topAnchor)
            }
            .onChange(of: pane) { _ in scrollToTop(proxy) }
            .onChange(of: detailSourceID) { _ in scrollToTop(proxy) }

            .background(SettingsOverlayScrollers())

            .animation(nil, value: pane)
            .animation(reduceMotion ? nil : .easeInOut(duration: 0.16), value: detailSourceID)
        }
    }

    private func scrollToTop(_ proxy: ScrollViewProxy) {
        var transaction = Transaction()
        transaction.animation = nil
        withTransaction(transaction) {
            proxy.scrollTo(SettingsLayout.topAnchor, anchor: .top)
        }
    }

    private func openWizard() {
        NSApp.activate(ignoringOtherApps: true)
        NASWizardWindow.shared.show(model: model)
    }

    private func sectionFooter(_ text: String) -> some View {
        Text(text).ffFont(.settingsCaption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .padding(.horizontal, 2)
    }

    private func noteText(_ text: String, tint: Color = .secondary) -> some View {
        Text(text).ffFont(.settingsCaption)
            .foregroundStyle(tint)
            .fixedSize(horizontal: false, vertical: true)
    }

    private var appearanceBinding: Binding<AppearanceChoice> {
        Binding(get: { model.appearanceChoice }, set: { model.appearanceChoice = $0 })
    }

    @ViewBuilder private var detail: some View {
        Group {
            switch pane {
            case .general: generalForm
            case .search: searchPane
            case .ai: aiForm
            case .advanced: advancedForm
            }
        }
        .id(pane)
    }

    private var generalForm: some View {
        VStack(alignment: .leading, spacing: 22) {

            SettingsCard("启动") {
                SettingsSwitchRow("登录时启动闪寻", isOn: Binding(get: { model.launchAtLogin },
                                                              set: { model.setLaunchAtLogin($0) }))
                    .settingsRow()
                    .accessibilityIdentifier("launch-at-login")
                if let message = model.launchAtLoginMessage {
                    SettingsRowDivider()
                    noteText(message, tint: .orange).settingsRow()
                }
            }

            SettingsCard("快捷键") {
                ShortcutSettingRow(model: model).settingsRow()
            }

            SettingsCard("上手导览",
                         footer: "六步演示：输入、换位置、筛类型、选择、钉住、关闭。"
                               + "在真实界面上自动播放，数据是通用的音乐/视频，不会碰你的真实文件。") {
                Button("重新观看上手导览") { TourRunner.shared.start(model: model) }
                    .settingsRow()
                    .accessibilityIdentifier("product-tour-replay")
            }

            SettingsCard("外观") {
                SettingsLabeledRow("外观") {
                    Picker("外观", selection: appearanceBinding) {
                        ForEach(AppearanceChoice.allCases) { choice in
                            Text(choice.title).tag(choice)
                        }
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()

                    .fixedSize()
                    .accessibilityIdentifier("appearance-choice")
                }
                .settingsRow()
            }

            SettingsCard("权限") {
                SettingsLabeledRow("完全磁盘访问") {
                    HStack(spacing: 8) {
                        Text(FullDiskAccess.isGranted ? "已授权" : "未授权")
                            .foregroundStyle(FullDiskAccess.isGranted ? .secondary : .primary)
                        if !FullDiskAccess.isGranted {
                            Button("授权…") { FullDiskAccess.openSettings() }
                        }
                    }
                }
                .settingsRow()
            }

            SettingsCard("关于") {
                SettingsLabeledRow("版本") {
                    HStack(spacing: 10) {
                        Text(AppVersion.current).foregroundStyle(.secondary)
                        Button(UpdateCheckText.button(checking: model.updateChecking)) {
                            model.checkForUpdates()
                        }
                        .disabled(model.updateChecking)
                        .accessibilityIdentifier("check-for-updates")
                    }
                }
                .settingsRow()
                if model.updateChecking {
                    SettingsRowDivider()
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        noteText("正在读取 GitHub 上的最新发布…")
                        Spacer(minLength: 0)
                    }
                    .settingsRow()
                } else if let outcome = model.updateOutcome {
                    SettingsRowDivider()
                    updateResultRow(outcome).settingsRow()
                }
            }
        }
    }

    private var searchForm: some View {
        VStack(alignment: .leading, spacing: 22) {

            SettingsCard("本地搜索范围",
                         footer: model.localSearchAvailabilityMessage.isEmpty
                            ? nil : model.localSearchAvailabilityMessage) {
                Picker("本地搜索范围", selection: localScopeBinding) {
                    ForEach(LocalScopeChoice.allCases) { choice in
                        Text(choice.title).tag(choice)
                    }
                }
                .pickerStyle(.radioGroup)
                .labelsHidden()

                .padding(.vertical, 3)
                .settingsRow()
                .accessibilityIdentifier("local-search-scope")

                if localScope == .selectedFolders {
                    ForEach(model.localFolders, id: \.path) { folder in
                        SettingsRowDivider()
                        HStack {
                            Image(systemName: "folder").foregroundStyle(.secondary)
                            Text(folder.path).lineLimit(1).truncationMode(.middle)
                            Spacer()
                            Button { model.removeLocalFolder(folder) } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("从搜索范围里移除")
                        }
                        .settingsRow()
                    }
                    SettingsRowDivider()
                    Button("添加文件夹…") { model.addLocalFolder() }
                        .settingsRow()
                        .accessibilityIdentifier("local-add-folder")
                }
            }

            SettingsCard("搜索内容",
                         footer: "打开后，除了文件名，也在这台 Mac 的 Spotlight 索引里搜文件内容。"
                               + "只影响本机，NAS 不参与；内容命中的结果会标「内容」，速度比只搜文件名慢。") {
                Toggle("也搜索文件内容", isOn: contentSearchBinding)
                    .settingsRow()
                    .accessibilityIdentifier("content-search-toggle")
            }

            SettingsCard("网络存储") {
                if model.nasSources.isEmpty {
                    Text("还没有添加网络存储。")
                        .foregroundStyle(.secondary)
                        .settingsRow()
                }
                ForEach(model.nasSources) { source in
                    if let row = model.sourceRow(source.id) {
                        if source.id != model.nasSources.first?.id { SettingsRowDivider() }
                        sourceRowView(source, row)
                    }
                }
                SettingsRowDivider()
                Button {
                    model.addSource(); openWizard()
                } label: {
                    Label("添加搜索来源…", systemImage: "plus")
                }
                .settingsRow()
                .accessibilityIdentifier("add-search-source")
            }

            if !model.enabled && !model.nasSources.isEmpty {
                SettingsCard("网络存储搜索") {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("已关闭，下面这些来源不会被搜索。")
                            Button("打开 NAS 搜索") { model.enabled = true; model.toggleNetwork() }
                        }
                    }
                    .settingsRow()
                }
            }

            if !model.status.isEmpty {
                noteText(model.status).padding(.horizontal, 2)
            }
        }
    }

    private var localScope: LocalScopeChoice {
        LocalScopeChoice.resolve(localEnabled: model.localEnabled, mode: model.localSearchMode)
    }

    private var contentSearchBinding: Binding<Bool> {
        Binding(get: { model.includeContentSearch },
                set: { model.setIncludeContentSearch($0) })
    }

    private var localScopeBinding: Binding<LocalScopeChoice> {
        Binding(get: { localScope }, set: { choice in
            switch choice {
            case .wholeMac:
                model.localEnabled = true
                model.setLocalSearchMode(.spotlight)
            case .selectedFolders:
                model.localEnabled = true
                model.setLocalSearchMode(.selectedFolders)
            case .off:
                model.localEnabled = false
                model.localSettingsChanged()
            }
        })
    }

    @ViewBuilder private var searchPane: some View {
        if let id = detailSourceID, let source = model.nasSources.first(where: { $0.id == id }) {
            sourceDetail(source).transition(.opacity)
        } else {
            searchForm.transition(.opacity)
        }
    }

    private func sourceRowView(_ source: NASSourceConfig, _ row: NASSourceRowModel) -> some View {
        HStack(spacing: 12) {
            Button { detailSourceID = source.id } label: {
                HStack(spacing: 12) {
                    VendorIcon(vendor: source.vendor, size: 20)
                        .foregroundStyle(.secondary).frame(width: 28)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(row.title)
                            .ffFont(.settingsBodyEmphasis)
                            .lineLimit(1).help(row.title)
                        HStack(spacing: 5) {
                            if row.health == .needsAttention {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .font(.caption2).foregroundStyle(.orange)
                            }
                            Text(row.detail).ffFont(.settingsCaption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        if !row.locations.isEmpty {
                            Text(row.locations).ffFont(.settingsCaption)
                                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                                .help(row.locations)
                        }
                    }
                    Spacer(minLength: 8)
                    Image(systemName: "chevron.right")
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(.tertiary)
                        .accessibilityHidden(true)
                }

                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("source-open-" + source.id)

            if let action = row.action {
                Button(action.buttonTitle) { model.runSourceAction(source.id, action) }
                    .controlSize(.small)
                    .accessibilityIdentifier("source-action-" + source.id)
            }

            Toggle("", isOn: Binding(get: { row.enabled },
                                     set: { model.setSourceEnabled(source.id, $0) }))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
                .help("参与搜索")
                .accessibilityIdentifier("source-enabled-" + source.id)
        }
        .settingsRow()
    }

    private func sourceDetail(_ source: NASSourceConfig) -> some View {
        VStack(alignment: .leading, spacing: 22) {
            VStack(alignment: .leading, spacing: 12) {
                Button { detailSourceID = nil } label: {
                    Label("搜索", systemImage: "chevron.left")
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("source-detail-back")

                SettingsCard {
                    identity(source)
                }
            }

            SettingsCard("搜索位置") {
                if source.scopes.isEmpty {
                    Label("还没有选择搜索位置，这台 NAS 现在搜不到文件。", systemImage: "exclamationmark.circle")
                        .foregroundStyle(.orange)
                        .settingsRow()
                } else {
                    ForEach(Array(source.scopes.enumerated()), id: \.element) { index, scope in
                        if index > 0 { SettingsRowDivider() }
                        Label(NASSourceRowModel.scopeDisplayName(scope), systemImage: "folder")
                            .settingsRow()
                    }
                }
                SettingsRowDivider()
                Button { model.editSource(source.id); openWizard() } label: {
                    Label("修改搜索位置…", systemImage: "slider.horizontal.3")
                }
                .settingsRow()
            }

            if source.vendor.requiresAccountPassword {
                SettingsCard("账号") {
                    SettingsLabeledRow("账号") { Text(source.username.isEmpty ? "未填写" : source.username) }
                        .settingsRow()
                    SettingsRowDivider()
                    Button("重新登录…") { model.reconnectSource(source.id) }
                        .settingsRow()
                        .accessibilityIdentifier("source-relogin")
                }
            } else {
                SettingsCard("授权") {
                    SettingsLabeledRow("登录方式") { Text("浏览器授权") }
                        .settingsRow()
                    SettingsRowDivider()
                    Button("重新授权…") { model.reconnectSource(source.id) }
                        .settingsRow()
                        .accessibilityIdentifier("source-relogin")
                }
            }

            SettingsCard("连接") {
                SettingsLabeledRow("地址") { Text(source.host.isEmpty ? "未填写" : source.host) }
                    .settingsRow()
            }

            SettingsCard("高级") {
                DisclosureGroup("协议与证书") {
                    VStack(alignment: .leading, spacing: 6) {
                        SettingsLabeledRow("协议") { Text(source.vendor.title) }
                        SettingsLabeledRow("端口") {
                            Text(source.effectivePort > 0 ? "\(source.effectivePort)" : "未检测")
                        }
                        if !source.certificateSHA256.isEmpty {
                            SettingsLabeledRow("证书") {
                                Text(String(source.certificateSHA256.prefix(16)) + "…")
                                    .font(.system(.caption, design: .monospaced))
                            }
                        }
                        if model.nativeProviders[source.id]?.isManagerAccount == true {
                            Label("使用管理员账号搜索，范围包含这台 NAS 的全部共享",
                                  systemImage: "exclamationmark.triangle.fill")
                                .ffFont(.settingsCaption).foregroundStyle(.orange)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    .ffFont(.settingsCaption).foregroundStyle(.secondary).padding(.top, 4)
                }
                .settingsRow()
            }

            Button("移除此搜索来源…", role: .destructive) {
                model.removeSource(source.id)
                detailSourceID = nil
            }
            .padding(.horizontal, 2)
            .accessibilityIdentifier("source-detail-remove")
        }
    }

    @ViewBuilder private func identity(_ source: NASSourceConfig) -> some View {
        let status = model.sourceStatus(source.id)
        HStack(spacing: 12) {
            VendorIcon(vendor: source.vendor, size: 22)
                .foregroundStyle(Color.accentColor)
                .frame(width: 44, height: 44)
                .background(Color.accentColor.opacity(colorScheme == .dark ? 0.22 : 0.12),
                            in: RoundedRectangle(cornerRadius: 12))
            VStack(alignment: .leading, spacing: 3) {
                Text(source.displayName)
                    .ffFont(.settingsPageTitle)
                    .lineLimit(1).truncationMode(.middle).help(source.displayName)
                Text(model.sourceRow(source.id)?.detail ?? "")
                    .ffFont(.settingsBody).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)
            Toggle("参与搜索", isOn: Binding(get: { source.enabled },
                                           set: { model.setSourceEnabled(source.id, $0) }))
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .settingsRow()

        SettingsRowDivider()

        SettingsLabeledRow("名称") {
            TextField(text: Binding(
                get: { model.nasSources.first(where: { $0.id == source.id })?.name ?? "" },
                set: { model.renameSource(source.id, to: $0) }),
                      prompt: Text(source.vendor.title)) { EmptyView() }
                .textFieldStyle(.roundedBorder)
                .multilineTextAlignment(.leading)
                .frame(width: 220)
                .accessibilityIdentifier("source-detail-name")
        }
        .settingsRow()

        if !status.message.isEmpty {
            SettingsRowDivider()
            noteText(status.message).settingsRow()
        }
    }

    @State private var confirmingHistoryClear = false

    @State private var historyMessage: String?

    @State private var promptCopied = false

    private var aiForm: some View {
        let history = model.aiHistorySummary
        let integration = model.aiIntegrationPrompt
        return VStack(alignment: .leading, spacing: 22) {
            SettingsCard("AI 访问") {
                SettingsSwitchRow("允许 AI 使用闪寻",
                                  isOn: Binding(get: { model.aiAccess.draft.isEnabled },
                                                set: { model.aiAccess.setEnabled($0) }))
                    .settingsRow()
                    .accessibilityIdentifier("ai-access-enabled")
            }

            if model.aiAccess.draft.isEnabled {
                SettingsCard("允许 AI 搜索的位置") {
                    ForEach(Array(model.aiAccessCandidates.enumerated()), id: \.element.id) { index, candidate in
                        if index > 0 { SettingsRowDivider() }
                        SettingsSwitchRow(candidate.name,
                                          isOn: Binding(get: { model.aiAccess.draft.allowedSources.contains(candidate.id) },
                                                        set: { model.aiAccess.setSource(candidate.id, allowed: $0) }))
                            .settingsRow()
                            .accessibilityIdentifier("ai-access-source-\(candidate.id)")
                    }
                    SettingsRowDivider()
                    VStack(alignment: .leading, spacing: 8) {
                        if model.aiAccess.draft.allowedSources.isEmpty {
                            noteText("至少选择一个位置才能保存。", tint: .orange)
                        }
                        HStack(spacing: 10) {
                            Button("保存") {
                                model.aiAccess.save(existing: model.aiAccessExistingSourceIDs)
                            }
                            .disabled(!model.aiAccess.canSave)
                            .accessibilityIdentifier("ai-access-save")
                            Button("撤销修改") { model.aiAccess.discard() }
                                .disabled(!model.aiAccess.isDirty)
                                .accessibilityIdentifier("ai-access-revert")
                            if model.aiAccess.isDirty {
                                noteText("未保存")
                            }
                        }
                        if let message = model.aiAccess.message {
                            noteText(message, tint: .orange)
                        }
                    }
                    .settingsRow()
                }
            }

            SettingsCard("MCP Helper") {
                SettingsLabeledRow("状态") {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(model.mcpHelperStatus.isHealthy ? Color.green : Color.secondary)
                            .frame(width: 7, height: 7)
                        Text(model.mcpHelperStatus.title)
                    }
                }
                .settingsRow()
                .accessibilityIdentifier("ai-helper-status")

                if !model.mcpHelperStatus.isHealthy {
                    SettingsRowDivider()
                    noteText(model.mcpHelperStatus.detail, tint: .orange).settingsRow()
                }
            }

            if model.isAIAccessGranted {
                SettingsCard(MCPIntegrationText.title) {
                    Text(integration.text)

                        .font(.system(size: SettingsTypography.body, design: .monospaced))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10)
                        .background(Color(nsColor: .textBackgroundColor))
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .accessibilityIdentifier("ai-prompt-text")
                        .settingsRow()

                    SettingsRowDivider()
                    HStack(spacing: 10) {
                        Button(MCPIntegrationText.copyButton) { copyPrompt(integration.text) }
                            .accessibilityIdentifier("ai-prompt-copy")
                        if promptCopied {
                            noteText(MCPIntegrationText.copied)
                        }
                        Spacer(minLength: 0)
                    }
                    .settingsRow()
                }
            } else if model.aiAccess.draft.isEnabled {
                Text(MCPIntegrationText.saveFirst)
                    .ffFont(.settingsCaption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 2)
                    .accessibilityIdentifier("ai-prompt-save-first")
            }

            SettingsCard("AI 历史") {
                SettingsLabeledRow("记录") { Text(history.title) }
                    .settingsRow()
                    .accessibilityIdentifier("ai-history-title")

                if history.isUnavailable {
                    SettingsRowDivider()
                    noteText(history.detail, tint: .orange).settingsRow()
                }
                SettingsRowDivider()
                VStack(alignment: .leading, spacing: 8) {
                    Button(AIHistoryText.clearButton) { confirmingHistoryClear = true }
                        .disabled(!history.canClear)
                        .accessibilityIdentifier("ai-history-clear")
                    if let historyMessage {
                        noteText(historyMessage)
                    }
                }
                .settingsRow()
            }
        }
        .alert(AIHistoryText.clearTitle, isPresented: $confirmingHistoryClear) {
            Button("清空", role: .destructive) { clearHistory() }
            Button("取消", role: .cancel) {}
        } message: {
            Text(AIHistoryText.clearDetail)
        }
    }

    private func clearHistory() {
        switch model.clearAIHistory() {
        case .cleared(let count): historyMessage = AIHistoryText.cleared(count)
        case .failed: historyMessage = AIHistoryText.clearFailed
        case .unavailable: historyMessage = AIHistoryText.clearUnavailable
        }
    }

    private func copyPrompt(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        promptCopied = true
    }

    @State private var diagnosticsShown = false

    private var advancedForm: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsCard("诊断") {
                Button("运行连接诊断…") {
                    model.runConnectionDiagnostics()
                    diagnosticsShown = true
                }
                .settingsRow()
                .accessibilityIdentifier("run-diagnostics")
                SettingsRowDivider()
                Button("导出诊断报告…") { model.exportDiagnostics() }
                    .settingsRow()

                if diagnosticsShown {
                    ForEach(model.nasSources) { source in
                        SettingsRowDivider()
                        VStack(alignment: .leading, spacing: 4) {
                            Text(source.displayName)
                                .ffFont(.settingsBodyEmphasis)
                            ForEach(Array(ConnectionDiagnostics.summary(
                                config: source,
                                status: model.sourceStatus(source.id),
                                ready: model.nativeProviders[source.id]?.ready == true,
                                evidence: model.deviceEvidence[source.id] ?? .unknown).enumerated()),
                                    id: \.offset) { _, line in
                                HStack(spacing: 6) {
                                    Image(systemName: line.ok ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                        .font(.caption2)
                                        .foregroundStyle(line.ok ? .green : .orange)
                                    Text(line.title).ffFont(.settingsCaption).foregroundStyle(.secondary)
                                        .frame(width: 64, alignment: .leading)
                                    Text(line.value).ffFont(.settingsCaption)
                                }
                            }
                        }
                        .settingsRow()
                    }
                }
            }

            SettingsCard("缓存") {
                Text("本版搜索不落地缓存，无需清理。")
                    .ffFont(.settingsCaption)
                    .foregroundStyle(.secondary)
                    .settingsRow()
            }

            SettingsCard("实验性功能") {
                SettingsSwitchRow("显示实验性搜索来源",
                                  isOn: Binding(get: { model.showExperimentalSources },
                                                set: { model.setShowExperimentalSources($0) }))
                    .settingsRow()
                    .accessibilityIdentifier("experimental-sources")
            }

        }
    }

    @ViewBuilder private func updateResultRow(_ outcome: UpdateCheck.Outcome) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: updateSymbol(outcome))
                .ffFont(.settingsCaption)
                .foregroundStyle(updateTint(outcome))
            Text(UpdateCheckText.message(for: outcome))
                .ffFont(.settingsCaption)
                .fixedSize(horizontal: false, vertical: true)
            if let title = UpdateCheckText.linkTitle(for: outcome) {
                Button(title) { model.openReleasePage(for: outcome) }
                    .controlSize(.small)
            }
        }
    }

    private func updateSymbol(_ outcome: UpdateCheck.Outcome) -> String {
        switch outcome {
        case .upToDate: return "checkmark.circle.fill"
        case .updateAvailable: return "arrow.down.circle.fill"
        case .incomparable: return "info.circle.fill"
        case .failed: return "exclamationmark.circle.fill"
        }
    }

    private func updateTint(_ outcome: UpdateCheck.Outcome) -> Color {
        switch outcome {
        case .upToDate: return .green
        case .updateAvailable: return .accentColor
        case .incomparable: return .secondary
        case .failed: return .orange
        }
    }
}

private enum SettingsLayout {

    static let contentMaxWidth: CGFloat = 560

    static let topAnchor = "settings-content-top"
}

enum FullDiskAccess {
    static var isGranted: Bool {
        let probe = URL(fileURLWithPath: "/Library/Application Support/com.apple.TCC")
        guard FileManager.default.fileExists(atPath: probe.path) else {

            return false
        }
        let contents = try? FileManager.default.contentsOfDirectory(atPath: probe.path)
        return contents != nil
    }
    static func openSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles") {
            _ = NSWorkspace.shared.open(url)
        }
    }
}
