import SwiftUI
import FlashFindCore

struct NASSourceWizardView: View {
    @ObservedObject var model: AppModel

    @FocusState private var addressFocused: Bool

    @FocusState private var authorizeCodeFocused: Bool

    @State private var showAllNearbyDevices = false

    @State private var showingNearbyDevices = false

    @StateObject private var discovery = LocalNetworkDiscovery()

    @State private var portText = ""

    @State private var basePathText = ""

    @State private var page: SourceWizardPage = .source

    @State private var forward = true

    private var hiddenDeviceCount: Int { discovery.devices.count - visibleDevices.count }

    private var visibleDevices: [DiscoveredDevice] {
        showAllNearbyDevices ? discovery.devices : NetworkDiscovery.shownByDefault(discovery.devices)
    }

    private var isEditing: Bool { model.selectedSourceID != nil && model.nasSources.contains { $0.id == model.selectedSourceID } }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            pages
            Divider()
            footer
        }
        .frame(width: 560, height: 620)
        .background(WindowBackdrop())
        .onAppear {
            portText = PortField.text(for: model.draftSource.port)
            basePathText = BasePathField.text(for: model.draftSource.basePath)

            page = SourceWizardFlow.enteringPage(isEditing: isEditing, isConnected: model.draftConnected)

            if AppEnvironment.isPreview,
               let raw = ProcessInfo.processInfo.environment["FF_UI_WIZARD_PAGE"],
               let forced = SourceWizardPage(rawValue: Int(raw) ?? 0) {
                page = forced
            }

            if AppEnvironment.isPreview,
               let raw = ProcessInfo.processInfo.environment["FF_UI_WIZARD_VENDOR"],
               let vendor = NASSourceConfig.Vendor(rawValue: raw) {
                model.setDraftVendor(vendor)
            }
        }
        .onDisappear { discovery.stop() }

        .sheet(isPresented: $showingNearbyDevices, onDismiss: { discovery.stop() }) {
            NearbyDevicesSheet(
                devices: visibleDevices,
                hiddenCount: hiddenDeviceCount,
                showingAll: showAllNearbyDevices,
                isScanning: discovery.isScanning,
                message: discovery.statusMessage,
                onPick: { device in
                    model.applyDiscoveredDevice(device)
                    showingNearbyDevices = false
                    go(to: .connection)
                },
                onToggleAll: { showAllNearbyDevices.toggle() },
                onRescan: { discovery.rescan(existing: model.nasSources) },
                onClose: { showingNearbyDevices = false }
            )
        }

        .onChange(of: model.draftSource.id) { _ in
            portText = PortField.text(for: model.draftSource.port)
            basePathText = BasePathField.text(for: model.draftSource.basePath)
        }

        .onChange(of: model.draftSource.vendor) { _ in
            basePathText = BasePathField.text(for: model.draftSource.basePath)
        }

        .onChange(of: model.draftSource.basePath) { value in
            let expected = BasePathField.text(for: value)
            if basePathText != expected { basePathText = expected }
        }

        .onChange(of: model.draftSource.port) { value in
            let expected = PortField.text(for: value)
            if portText != expected { portText = expected }
        }

        .onChange(of: model.draftAwaitingAuthorizeCode) { waiting in
            if waiting { authorizeCodeFocused = true }
        }

        .onChange(of: model.draftConnected) { connected in

            go(to: connected ? .scope : SourceWizardFlow.page(afterDisconnectingFrom: page))
        }

        .alert("确认这台 NAS 的证书", isPresented: trustAlertBinding) {
            Button("取消", role: .cancel) { model.rejectDraftTrust() }
            Button("信任并继续") { model.confirmDraftTrust() }
        } message: {
            if let candidate = model.nasTrustCandidate {
                Text("设备 \(candidate.host):\(candidate.port)\n\n证书指纹\n\(candidate.displayFingerprint)\n\n\(candidate.expired ? "这张证书已过期，家用 NAS 常见。确认无误再继续。" : "请核对指纹后再继续。")\n\n闪寻不会把证书装进系统信任库。")
            }
        }
    }

    private var trustAlertBinding: Binding<Bool> {
        Binding(get: { model.nasTrustCandidate != nil && !model.draftBusy },
                set: { if !$0 && !model.draftBusy { model.rejectDraftTrust() } })
    }

    private func go(to target: SourceWizardPage) {
        guard target != page else { return }
        forward = SourceWizardFlow.direction(from: page, to: target) >= 0
        withAnimation(.easeInOut(duration: 0.24)) { page = target }
    }

    private var pageTransition: AnyTransition {
        let entering: Edge = forward ? .trailing : .leading
        let leaving: Edge = forward ? .leading : .trailing
        return .asymmetric(
            insertion: .move(edge: entering).combined(with: .opacity),
            removal: .move(edge: leaving).combined(with: .opacity)
        )
    }

    private var pages: some View {
        ZStack {
            switch page {
            case .source:
                sourcePage.transition(pageTransition)
            case .connection:
                connectionPage.transition(pageTransition)
            case .scope:
                scopePage.transition(pageTransition)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
    }

    private var header: some View {
        HStack(spacing: 10) {
            if isEditing {
                Button { model.addSource() } label: { Label("搜索来源", systemImage: "chevron.left") }
                    .buttonStyle(.plain).foregroundStyle(.secondary)
            }
            VendorIcon(vendor: model.draftSource.vendor, size: 20)
            VStack(alignment: .leading, spacing: 2) {
                Text(isEditing ? "编辑 \(model.draftSource.displayName)" : "添加搜索来源")
                    .font(.headline).lineLimit(1)
                Text(subtitle).font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    private var subtitle: String {
        if model.draftBusy { return "正在连接…" }
        if model.draftConnected && !model.draftSource.scopes.isEmpty { return "已连接，可以搜索了" }
        if model.draftConnected { return "已连接，请选择搜索位置" }

        return SourceWizardFlow.subtitle(for: page)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if SourceWizardFlow.canGoBack(from: page, isEditing: isEditing) {
                FFSecondaryButton("上一步") { go(to: .source) }
                    .accessibilityIdentifier("wizard-back")
            }
            if page == .scope, model.draftConnected {
                FFSecondaryButton("断开", action: model.disconnectDraft)
            }
            Spacer()

            FFSecondaryButton("取消") {
                model.cancelDraft()
                NASWizardWindow.shared.close()
            }

            if page == .connection, !isEditing {
                FFSecondaryButton("仅保存") { commitAndClose() }
                    .disabled(model.draftBusy || model.draftSettling)
                    .help("先记下配置，之后再连接")
            }
            primaryButton
        }
        .padding(.horizontal, 20).padding(.vertical, 14)
        .background(.ultraThinMaterial)
    }

    @ViewBuilder private var primaryButton: some View {
        switch page {
        case .source:

            EmptyView()
        case .connection:
            if isEditing {
                FFPrimaryButton("保存", enabled: !(model.draftBusy || model.draftSettling)) {
                    commitAndClose()
                }
            } else if model.draftConnected {

                FFPrimaryButton("完成", enabled: !model.draftSource.scopes.isEmpty) {
                    commitAndClose()
                }
            } else {
                FFPrimaryButton(model.draftBusy ? "正在连接…" : "连接",
                                systemImage: "bolt.horizontal.circle",
                                enabled: model.canConnectDraft) {
                    model.connectDraft()
                }
            }
        case .scope:

            FFPrimaryButton("完成",
                            enabled: !(model.draftBusy || model.draftSettling
                                       || model.draftSource.scopes.isEmpty)) {
                commitAndClose()
            }
        }
    }

    private func commitAndClose() {
        Task { @MainActor in
            if await model.commitDraft() { NASWizardWindow.shared.close() }
        }
    }

    @ViewBuilder private var sourcePage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if !model.draftConnected, !isEditing {
                    typeEntrySection
                } else if page == .source {

                    Text("请从搜索来源里选一台设备。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 24)
        }
    }

    private var typeEntrySection: some View {
        FFSettingsSection(title: "搜索来源") {
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3),
                      spacing: 10) {
                ForEach(entryVendors) { vendor in
                    vendorEntry(vendor)
                }
                nearbyEntry
            }
        }
    }

    private var entryVendors: [NASSourceConfig.Vendor] {
        let list = model.selectableVendors
        return list.contains(model.draftSource.vendor) ? list : list + [model.draftSource.vendor]
    }

    private func vendorEntry(_ vendor: NASSourceConfig.Vendor) -> some View {
        let picked = model.draftSource.vendor == vendor
        return Button {

            model.setDraftVendor(vendor)
            if !vendor.nativelySupported { model.setDraftStatus(vendor.supportMessage) }

            go(to: .connection)
        } label: {
            entryLabel(vendor.shortTitle, picked: picked) {

                VendorIcon(vendor: vendor, size: 28)
            }
        }
        .buttonStyle(.plain)
        .help(vendor.title)
        .accessibilityIdentifier("source-type-" + vendor.rawValue)
    }

    private var nearbyEntry: some View {
        Button(action: openNearby) {
            entryLabel("附近的设备", picked: false) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 26)).foregroundStyle(Color.secondary)
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("nearby-open")
    }

    private func entryLabel<Icon: View>(_ title: String, picked: Bool,
                                       @ViewBuilder icon: () -> Icon) -> some View {
        VStack(spacing: 9) {
            icon().frame(height: 30)
            Text(title).font(.callout)
        }
        .frame(maxWidth: .infinity, minHeight: 88)
        .padding(.horizontal, 8)
        .background(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .fill(picked ? Color.accentColor.opacity(0.14)
                         : Color(nsColor: .quaternaryLabelColor).opacity(0.3)))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
            .stroke(picked ? Color.accentColor : Color.clear, lineWidth: 1.5))
        .contentShape(Rectangle())
    }

    private func openNearby() {
        showingNearbyDevices = true
        discovery.start(existing: model.nasSources)
    }

    private var connectionPage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                connectionSection
                if !model.draftStatus.isEmpty { statusSection }
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 24)
        }

        .onAppear { if !isEditing { addressFocused = true } }
        .transition(pageTransition)
    }

    @ViewBuilder private var connectionSection: some View {
        if !model.draftConnected {
            let labels = SourceConnectionLabels.forVendor(model.draftSource.vendor)
            FFSettingsSection(title: "连接信息") {
                VStack(spacing: 16) {

                    HStack(alignment: .center, spacing: 14) {
                        fieldRow(labels.addressLabel) {
                            TextField(labels.addressPlaceholder, text: $model.draftSource.host)
                                .textFieldStyle(.roundedBorder)
                                .focused($addressFocused)
                                .accessibilityIdentifier("nas-host")
                        }
                        fieldRow("端口") {

                            TextField(labels.portPlaceholder, text: $portText)
                                .textFieldStyle(.roundedBorder)
                                .accessibilityIdentifier("nas-port")
                                .onChange(of: portText) { value in model.setDraftPort(value) }
                        }
                        .frame(width: 120)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)

                    if model.draftAllowsBasePath || model.draftAllowsPlainHTTPChoice {
                        HStack(alignment: .center, spacing: 14) {
                            if model.draftAllowsBasePath {
                                fieldRow("路径") {
                                    TextField("/dav", text: $basePathText)
                                        .textFieldStyle(.roundedBorder)
                                        .accessibilityIdentifier("nas-base-path")
                                        .onChange(of: basePathText) { value in model.setDraftBasePath(value) }
                                }
                            }

                            if model.draftAllowsPlainHTTPChoice {
                                fieldRow("协议") {
                                    Picker("协议", selection: protocolChoiceBinding) {
                                        ForEach(NASProtocolChoice.allCases) { choice in
                                            Text(choice.title).tag(choice)
                                        }
                                    }
                                    .pickerStyle(.segmented)
                                    .labelsHidden()
                                    .accessibilityIdentifier("nas-protocol-choice")
                                }
                                .frame(width: 210)
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    Divider().padding(.vertical, 2)

                    if AuthorizeCodeField.isInline(for: model.draftSource.vendor) {
                        HStack(alignment: .bottom, spacing: 14) {
                            fieldRow("授权") {
                                Button {
                                    model.requestDraftAuthorizeCode()
                                } label: {
                                    Label("获取授权码", systemImage: "safari")
                                        .frame(maxWidth: .infinity)
                                }
                                .controlSize(.large)
                                .accessibilityIdentifier("nas-get-authorize-code")
                            }
                            .frame(width: 148)
                            fieldRow("授权码") {
                                TextField("在浏览器授权后粘贴到这里",
                                          text: $model.draftAuthorizeCode)
                                    .textFieldStyle(.roundedBorder)
                                    .focused($authorizeCodeFocused)
                                    .accessibilityIdentifier("nas-authorize-code")
                            }
                        }
                    }

                    if model.draftSource.vendor.requiresAccountPassword {
                        HStack(alignment: .bottom, spacing: 14) {
                            fieldRow("账号") {
                                TextField("nasuser", text: $model.draftSource.username)
                                    .textFieldStyle(.roundedBorder)
                                    .accessibilityIdentifier("nas-user")
                            }
                            fieldRow("密码") {

                                PlainSecureField(text: $model.nativeNASPassword, placeholder: "必填",
                                                accessibilityID: "nas-password")
                                    .frame(height: 22)
                            }
                        }
                    }

                    if !model.draftSource.host.isEmpty, model.draftSource.hostName.isEmpty {
                        rowError("格式不对，请填 IP 或域名")
                    }
                    if model.draftSource.port != 0, !model.draftSource.hasPort {
                        rowError("端口需在 1～65535 之间")
                    }

                    HStack(spacing: 8) {
                        Toggle(model.draftSource.vendor.requiresAccountPassword ? "记住密码" : "记住授权",
                               isOn: Binding(
                            get: { model.draftSource.rememberPassword },
                            set: { model.setDraftRememberPassword($0) }))
                            .font(.callout)
                        Spacer()
                    }
                    .padding(.top, 2)
                    fieldRow("名称") {
                        TextField("可留空，默认用类型名", text: $model.draftSource.name)
                            .textFieldStyle(.roundedBorder)
                            .accessibilityIdentifier("nas-name")
                    }

                    if model.draftOffersPlainHTTPRetry {
                        HStack {
                            FFPrimaryButton("改用明文 HTTP 重试", systemImage: "arrow.triangle.2.circlepath") {
                                model.retryDraftUsingPlainHTTP()
                            }
                            .accessibilityIdentifier("nas-retry-plain-http")
                            Spacer()
                        }
                    }
                }
            }

            if let reason = model.connectDisabledReason {
                rowHint(reason)
            }

            if !model.draftSource.vendor.hasAdapter {
                rowHint("\(model.draftSource.vendor.title) 尚未接入原生搜索。点「连接」会说明原因，配置可以先保存。")
            } else if model.draftSource.vendor.adapterStatus == .portedUnverified {

                rowHint(model.draftSource.vendor.supportMessage)
            }

            if let hint = model.draftCredentialResetHint {
                rowHint(hint)
            }
        }
    }

    private func fieldRow<Content: View>(_ label: String,
                                        @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(label)
                .font(.system(.caption, weight: .medium))
                .foregroundStyle(.secondary)
            content()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var protocolChoiceBinding: Binding<NASProtocolChoice> {
        Binding(
            get: { NASProtocolChoice(usesPlainHTTP: model.draftUsesPlainHTTP) },
            set: { model.setDraftPlainHTTP($0.usesPlainHTTP) })
    }

    private func rowError(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.caption).foregroundStyle(.orange)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func rowHint(_ text: String) -> some View {
        Label(text, systemImage: "info.circle")
            .font(.caption).foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var scopeFooter: String {
        let scopes = model.draftSource.scopes
        if scopes.isEmpty { return "可以勾选多个。搜索会一次覆盖所有选中的目录。" }
        if scopes == [NASScopeLabel.wholeRoot] { return "已选：\(NASScopeLabel.wholeRootName)" }
        return "已选 \(scopes.count) 个目录"
    }

    private var scopePage: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                sharesSection
                if !model.draftStatus.isEmpty { statusSection }
            }
            .padding(.horizontal, 24)
            .padding(.top, 22)
            .padding(.bottom, 24)
        }
        .transition(pageTransition)
    }

    @ViewBuilder private var sharesSection: some View {
        if model.draftConnected {

            if model.draftUsesAdminAccount {
                FFErrorBanner(message: model.adminAccountWarning)
            }
            FFSettingsSection(
                title: "选择搜索位置",
                footer: scopeFooter,
                trailing: {

                    if model.offersBulkDraftScopeSelection {

                        HStack(spacing: 14) {
                            Button("全选") { model.selectAllDraftScopes() }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                                .disabled(!model.canSelectAllDraftScopes)
                                .accessibilityIdentifier("scopes-select-all")
                            Button("取消全选") { model.clearAllDraftScopes() }
                                .buttonStyle(.plain)
                                .foregroundStyle(Color.accentColor)
                                .disabled(!model.canClearAllDraftScopes)
                                .accessibilityIdentifier("scopes-clear-all")
                        }
                        .font(.callout)
                    }
                }
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    if model.draftAvailableShares.isEmpty {
                        Label("这个账号看不到任何共享目录。请检查账号权限。", systemImage: "exclamationmark.circle")
                            .font(.callout).foregroundStyle(.secondary)
                    }

                    ForEach(model.draftAvailableShares, id: \.self) { share in
                        let picked = model.draftSource.scopes.contains(share)
                        Button {
                            model.toggleDraftScope(share)
                        } label: {
                            HStack(spacing: 10) {
                                Image(systemName: picked ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(picked ? Color.accentColor : Color.secondary)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(NASScopeLabel.text(for: share)).font(.callout)

                                    if !NASScopeLabel.isWholeRoot(share) {
                                        Text(share).font(.caption).foregroundStyle(.secondary)
                                    }
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                        .accessibilityIdentifier("scope-" + share)
                    }
                }
            }
        }
    }

    private var statusSection: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: model.draftStatus.contains("失败") || model.draftStatus.contains("找不到") ? "exclamationmark.circle" : "info.circle")
                .foregroundStyle(.secondary)
            Text(model.draftStatus).font(.callout).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color(nsColor: .quaternaryLabelColor).opacity(0.3)))
    }
}

private struct NearbyDevicesSheet: View {
    let devices: [DiscoveredDevice]
    let hiddenCount: Int
    let showingAll: Bool
    let isScanning: Bool
    let message: String
    let onPick: (DiscoveredDevice) -> Void
    let onToggleAll: () -> Void
    let onRescan: () -> Void
    let onClose: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text("附近的设备").font(.headline)
                if isScanning { ProgressView().controlSize(.small) }
                Spacer()
                Button("关闭", action: onClose)
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(.ultraThinMaterial)

            Divider()

            ScrollView {
                VStack(spacing: 6) {
                    if devices.isEmpty {
                        Text(isScanning ? "正在查找…" : message)
                            .font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.vertical, 6)
                    }
                    ForEach(devices) { device in
                        Button { onPick(device) } label: { row(device) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("nearby-device-" + device.id)
                    }
                }
                .padding(16)
            }

            Divider()

            HStack(spacing: 10) {
                if hiddenCount > 0 || showingAll {
                    Button(showingAll ? "只看 NAS 与文件服务器" : "显示全部（还有 \(hiddenCount) 台）",
                           action: onToggleAll)
                        .controlSize(.small)
                        .accessibilityIdentifier("nearby-show-all")
                }
                Spacer()
                Button("重新查找", action: onRescan)
                    .controlSize(.small)
                    .disabled(isScanning)
                    .accessibilityIdentifier("nearby-rescan")
            }
            .padding(.horizontal, 16).padding(.vertical, 10)
            .background(.ultraThinMaterial)
        }
        .frame(width: 440, height: 420)
        .background(.regularMaterial)
    }

    private func row(_ device: DiscoveredDevice) -> some View {
        HStack(spacing: 8) {

            if let hint = device.vendorHint {

                VendorIcon(vendor: hint, size: 18)
                    .frame(width: 18)
            } else {
                Image(systemName: "server.rack")
                    .frame(width: 18).foregroundStyle(.secondary)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(device.name.isEmpty ? device.host : device.name)
                    .font(.callout).lineLimit(1)
                Text(device.addressText)
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer(minLength: 0)

            if device.kind != .nas {
                Text(device.kind.title)
                    .font(.caption2).foregroundStyle(.secondary)
                    .accessibilityIdentifier("nearby-kind-" + device.id)
            }

            if device.alreadyAdded {
                Text("已添加").font(.caption2).foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, 10).padding(.vertical, 7)
        .background(RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color(nsColor: .quaternaryLabelColor).opacity(0.25)))
        .contentShape(Rectangle())
    }
}
