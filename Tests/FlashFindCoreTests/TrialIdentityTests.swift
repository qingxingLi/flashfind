import XCTest
@testable import FlashFindCore

final class TrialIdentityTests: XCTestCase {

    func testProductionAndTrialBundleIDsAreDistinct() {
        XCTAssertEqual(AppIdentity.productionBundleID, "com.flashfind.v2")
        XCTAssertEqual(AppIdentity.trialBundleID, "com.flashfind.v2.trial")
        XCTAssertNotEqual(AppIdentity.productionBundleID, AppIdentity.trialBundleID)
    }

    func testTestHostIsNotTreatedAsTrial() {
        XCTAssertFalse(AppIdentity.isTrial)
        XCTAssertFalse(AppIdentity.isTrialBundleID(AppIdentity.currentBundleID))
    }

    func testTrialBundleIDRecognition() {
        XCTAssertTrue(AppIdentity.isTrialBundleID(AppIdentity.trialBundleID))
        XCTAssertFalse(AppIdentity.isTrialBundleID("com.flashfind.v2.trialcheck1203g"))
        XCTAssertFalse(AppIdentity.isTrialBundleID(AppIdentity.productionBundleID))
        XCTAssertFalse(AppIdentity.isTrialBundleID("com.flashfind.v2.mcp"))
        XCTAssertFalse(AppIdentity.isTrialBundleID("com.other.app"))
    }

    func testHelperIdentifierDerivesFromTheApp() {
        XCTAssertEqual(AppIdentity.helperBundleID(from: AppIdentity.productionBundleID),
                       "com.flashfind.v2.mcp")
        XCTAssertEqual(AppIdentity.helperBundleID(from: AppIdentity.trialBundleID),
                       "com.flashfind.v2.trial.mcp")
    }

    func testKeychainServiceIsIsolatedPerBundleID() {
        XCTAssertEqual(AppIdentity.keychainService(from: AppIdentity.productionBundleID),
                       "com.flashfind.v2.credentials")
        XCTAssertEqual(AppIdentity.keychainService(from: AppIdentity.trialBundleID),
                       "com.flashfind.v2.trial.credentials")
        XCTAssertNotEqual(AppIdentity.currentKeychainService,
                          AppIdentity.keychainService(from: AppIdentity.trialBundleID))
    }

    func testHandoffGoesToProductionBuildOnlyFromTrial() {
        XCTAssertEqual(AppIdentity.handoffBundleID(isTrial: true), AppIdentity.productionBundleID)
        XCTAssertEqual(AppIdentity.handoffBundleID(isTrial: false), AppIdentity.currentBundleID)
    }

    func testTrialSocketPathDiffersFromProduction() {
        let home = URL(fileURLWithPath: "/Users/someone")
        let production = AuthoritySocketPath.standard(home: home)
        let trial = AuthoritySocketPath.standard(home: home, trial: true)
        XCTAssertEqual(production, "/Users/someone/Library/Application Support/FlashFind2/ipc/mcp.sock")
        XCTAssertEqual(trial, "/Users/someone/Library/Application Support/FlashFind2/ipc/mcp-trial.sock")
        XCTAssertNotEqual(production, trial)
        XCTAssertEqual(AuthoritySocketPath.directory(of: production), AuthoritySocketPath.directory(of: trial))
    }

    func testCommittedInfoPlistStaysProductionIdentity() throws {
        let root = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let data = try Data(contentsOf: root.appendingPathComponent("Resources/Packaging/Info.plist"))
        let plist = try XCTUnwrap(try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
                                      as? [String: Any])
        XCTAssertEqual(plist["CFBundleIdentifier"] as? String, AppIdentity.productionBundleID)
        XCTAssertNil(plist["FlashFindAcceptanceRecording"])
        XCTAssertNil(plist["FlashFindTrialBuild"])
    }
}
