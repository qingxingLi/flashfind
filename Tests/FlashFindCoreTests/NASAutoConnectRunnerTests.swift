import XCTest
@testable import FlashFindCore

@MainActor
final class NASAutoConnectRunnerTests: XCTestCase {
    private struct Boom: Error { let tag: String }

    private func otpError() -> FlashFindError {
        .coreFailure(kind: "NeedsOTP", reason: nil, apiCode: 403)
    }

    func testFirstAttemptSucceeds() async {
        var attempts = 0; var sleeps: [TimeInterval] = []
        let runner = NASAutoConnectRunner()
        runner.attempt = { attempts += 1; return true }
        runner.sleep = { sleeps.append($0) }

        let outcome = await runner.run()
        XCTAssertEqual(attempts, 1)
        XCTAssertEqual(sleeps, [])
        if case .connected = outcome { } else { XCTFail("应当是 connected") }
    }

    func testRetriesUntilNetworkComesBack() async {
        var attempts = 0; var sleeps: [TimeInterval] = []
        let runner = NASAutoConnectRunner()
        runner.attempt = {
            attempts += 1
            if attempts < 3 { throw URLError(.cannotConnectToHost) }
            return true
        }
        runner.sleep = { sleeps.append($0) }

        let outcome = await runner.run()
        XCTAssertEqual(attempts, 3)
        XCTAssertEqual(sleeps, [5, 15])
        if case .connected = outcome { } else { XCTFail("应当是 connected") }
    }

    func testGivesUpAfterBudgetedAttempts() async {
        var attempts = 0; var sleeps: [TimeInterval] = []
        let runner = NASAutoConnectRunner()
        runner.attempt = { attempts += 1; throw URLError(.timedOut) }
        runner.sleep = { sleeps.append($0) }

        let outcome = await runner.run()
        XCTAssertEqual(attempts, NASAutoConnectPolicy.maxAttempts)
        XCTAssertEqual(sleeps, NASAutoConnectPolicy.backoff)
        guard case let .failed(count, error) = outcome else { return XCTFail("应当是 failed") }
        XCTAssertEqual(count, NASAutoConnectPolicy.maxAttempts)
        XCTAssertTrue(error is URLError)
    }

    func testDoesNotRetryWhenDeviceWantsOTP() async {
        var attempts = 0; var sleeps: [TimeInterval] = []
        let runner = NASAutoConnectRunner()
        runner.attempt = { attempts += 1; throw self.otpError() }
        runner.sleep = { sleeps.append($0) }

        guard case .failed = await runner.run() else { return XCTFail("应当是 failed") }
        XCTAssertEqual(attempts, 1, "OTP 失败重试无意义，且会加速设备侧限流")
        XCTAssertEqual(sleeps, [])
        XCTAssertFalse(NASAutoConnectPolicy.shouldRetry(otpError()))
        XCTAssertFalse(NASAutoConnectPolicy.shouldRetry(
            FlashFindError.coreFailure(kind: "OTPRejected", reason: nil, apiCode: 403)))
    }

    func testDoesNotRetryWhenDeviceWantsBrowserAuthorization() async {
        let error = FlashFindError.authorizationRequired(
            url: URL(string: "https://nas.example.com/oauth")!, validFor: 300, rejected: false)
        var attempts = 0; var sleeps: [TimeInterval] = []
        let runner = NASAutoConnectRunner()
        runner.attempt = { attempts += 1; throw error }
        runner.sleep = { sleeps.append($0) }

        guard case .failed = await runner.run() else { return XCTFail("应当是 failed") }
        XCTAssertEqual(attempts, 1, "授权挑战必须一次停手")
        XCTAssertEqual(sleeps, [])
        XCTAssertFalse(NASAutoConnectPolicy.shouldRetry(error))
    }

    func testStopsRetryingAfterUserDisconnects() async {
        var attempts = 0; var valid = true
        let runner = NASAutoConnectRunner()
        runner.attempt = { attempts += 1; throw URLError(.timedOut) }
        runner.stillValid = { valid }
        runner.sleep = { _ in if attempts >= 2 { valid = false } }

        guard case .settled = await runner.run() else { return XCTFail("应当是 settled") }
        XCTAssertEqual(attempts, 2, "意图作废后不该再发起新的连接")
    }

    func testBackoffCoversEveryRetryGap() {
        XCTAssertEqual(NASAutoConnectPolicy.backoff.count,
                       NASAutoConnectPolicy.maxAttempts - 1)
        for index in 0..<NASAutoConnectPolicy.backoff.count {
            XCTAssertEqual(NASAutoConnectPolicy.delay(afterFailure: index),
                           NASAutoConnectPolicy.backoff[index])
        }
        XCTAssertNil(NASAutoConnectPolicy.delay(afterFailure: NASAutoConnectPolicy.maxAttempts))
        XCTAssertNil(NASAutoConnectPolicy.delay(afterFailure: -1))
    }
}
