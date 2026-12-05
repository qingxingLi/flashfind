import AppKit
import SwiftUI
import FlashFindCore


extension AppModel {
    typealias PendingCredential = NASSourceWizardController.PendingCredential

    func addSource() { wizard.addSource() }
    func editSource(_ id: String) { wizard.editSource(id) }
    @discardableResult
    func saveDraft(rebuildProviders: Bool = true) -> Bool { wizard.saveDraft(rebuildProviders: rebuildProviders) }
    func removeSource(_ id: String) {
        wizard.removeSource(id)
        aiAccess.forgetSources(notExisting: aiAccessExistingSourceIDs)
    }
    func setDraftRememberPassword(_ value: Bool) { wizard.setDraftRememberPassword(value) }
    func setDraftPort(_ text: String) { wizard.setDraftPort(text) }
    func setDraftBasePath(_ text: String) { wizard.setDraftBasePath(text) }
    func setDraftVendor(_ vendor: NASSourceConfig.Vendor) { wizard.setDraftVendor(vendor) }
    func applyDiscoveredDevice(_ device: DiscoveredDevice) { wizard.applyDiscoveredDevice(device) }
    func setDraftPlainHTTP(_ value: Bool) { wizard.setDraftPlainHTTP(value) }
    func setSourceEnabled(_ id: String, _ value: Bool) { wizard.setSourceEnabled(id, value) }
    func renameSource(_ id: String, to name: String) { wizard.renameSource(id, to: name) }
    func setDraftStatus(_ message: String) { wizard.setDraftStatus(message) }
    func connectDraft() { wizard.connectDraft() }
    func requestDraftAuthorizeCode() { wizard.requestDraftAuthorizeCode() }
    func retryDraftUsingPlainHTTP() { wizard.retryDraftUsingPlainHTTP() }
    func confirmDraftTrust() { wizard.confirmDraftTrust() }
    func rejectDraftTrust() { wizard.rejectDraftTrust() }
    func toggleDraftScope(_ scope: String) { wizard.toggleDraftScope(scope) }
    func loadPreviewWizardDraftIfRequested() { wizard.loadPreviewWizardDraftIfRequested() }
    func loadPreviewSavedSourcesIfRequested() { wizard.loadPreviewSavedSourcesIfRequested() }
    func selectAllDraftScopes() { wizard.selectAllDraftScopes() }
    func clearAllDraftScopes() { wizard.clearAllDraftScopes() }
    var offersBulkDraftScopeSelection: Bool { wizard.offersBulkDraftScopeSelection }
    var canSelectAllDraftScopes: Bool { wizard.canSelectAllDraftScopes }
    var canClearAllDraftScopes: Bool { wizard.canClearAllDraftScopes }
    @discardableResult
    func commitDraft() async -> Bool { await wizard.commitDraft() }
    func disconnectDraft() { wizard.disconnectDraft() }
    func cancelDraft() { wizard.cancelDraft() }
    func openReconnectWizard(_ id: String, reason: String) {
        wizard.openReconnectWizard(id, reason: reason)
        NSApp.activate(ignoringOtherApps: true)
        NASWizardWindow.shared.show(model: self)
    }
    func persistSources() { wizard.persistSources() }
}
