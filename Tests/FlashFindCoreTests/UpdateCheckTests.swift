import XCTest
@testable import FlashFindCore

final class UpdateCheckTests: XCTestCase {

    private final class Recorder {
        var request: URLRequest?
    }

    private func response(_ code: Int,
                          url: URL = UpdateCheck.latestReleaseAPI) -> HTTPURLResponse {
        HTTPURLResponse(url: url, statusCode: code, httpVersion: "HTTP/1.1", headerFields: nil)!
    }

    private func releaseJSON(tag: String,
                             page: String? = "https://github.com/qingxingLi/flashfind/releases/tag/v1.0.2") -> Data {
        var object: [String: Any] = ["tag_name": tag]
        if let page { object["html_url"] = page }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    func testNumericComparisonIsNotLexicographic() {
        XCTAssertTrue(UpdateCheck.isNewer("1.0.10", than: "1.0.9"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0.9", than: "1.0.10"))
        XCTAssertTrue(UpdateCheck.isNewer("1.10.0", than: "1.9.9"))
        XCTAssertTrue(UpdateCheck.isNewer("2.0", than: "1.99.99"))
    }

    func testMissingSegmentsCountAsZero() {
        XCTAssertFalse(UpdateCheck.isNewer("1.0.0", than: "1.0"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0", than: "1.0.0"))
        XCTAssertTrue(UpdateCheck.isNewer("1.0.1", than: "1.0"))
        XCTAssertTrue(UpdateCheck.isNewer("1.1", than: "1.0.9"))
        XCTAssertFalse(UpdateCheck.isNewer("1.0", than: "1.0.1"))
    }

    func testTagPrefixIsIgnored() {
        XCTAssertTrue(UpdateCheck.isNewer("v1.0.2", than: "1.0.1"))
        XCTAssertTrue(UpdateCheck.isNewer("V1.1.0", than: "v1.0.1"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.0.1", than: "1.0.1"))
    }

    func testSameVersionIsNotNewer() {
        XCTAssertFalse(UpdateCheck.isNewer("1.0.1", than: "1.0.1"))
        XCTAssertFalse(UpdateCheck.isNewer("v1.0.1", than: "1.0.1"))
        XCTAssertFalse(UpdateCheck.isNewer(" 1.0.1 ", than: "1.0.1"))
    }

    func testPrereleaseIsOlderThanTheSameStableVersion() {
        XCTAssertFalse(UpdateCheck.isNewer("1.0.1-beta", than: "1.0.1"))
        XCTAssertTrue(UpdateCheck.isNewer("1.0.1", than: "1.0.1-beta"))
        XCTAssertTrue(UpdateCheck.isNewer("1.0.2-beta", than: "1.0.1"))
    }

    func testDevBuildHasNothingToCompare() {
        XCTAssertFalse(UpdateCheck.isComparable("开发构建"))
        XCTAssertFalse(UpdateCheck.isComparable(""))
        XCTAssertFalse(UpdateCheck.isComparable("v"))
        XCTAssertFalse(UpdateCheck.isComparable("1..0"))
        XCTAssertTrue(UpdateCheck.isComparable("1.0.1"))
        XCTAssertTrue(UpdateCheck.isComparable("v1.0.1"))
    }

    func testDisplayTagDropsThePrefix() {
        XCTAssertEqual(UpdateCheck.displayTag("v1.0.2"), "1.0.2")
        XCTAssertEqual(UpdateCheck.displayTag(" V1.0.2 "), "1.0.2")
        XCTAssertEqual(UpdateCheck.displayTag("1.0.2"), "1.0.2")
    }

    func testParseReadsTagAndPage() throws {
        let parsed = try UpdateCheck.parseLatestRelease(releaseJSON(tag: "v1.0.2"))
        XCTAssertEqual(parsed.tag, "v1.0.2")
        XCTAssertEqual(parsed.page?.absoluteString,
                       "https://github.com/qingxingLi/flashfind/releases/tag/v1.0.2")
    }

    func testParseWithoutPageStillYieldsTheTag() throws {
        let parsed = try UpdateCheck.parseLatestRelease(releaseJSON(tag: "v1.0.2", page: nil))
        XCTAssertEqual(parsed.tag, "v1.0.2")
        XCTAssertNil(parsed.page)
    }

    func testParseRejectsAnythingWithoutATag() {
        for body in ["not json", "[]", "{}", #"{"tag_name":""}"#, #"{"name":"v9.9.9"}"#] {
            XCTAssertThrowsError(try UpdateCheck.parseLatestRelease(Data(body.utf8)),
                                 "这段内容不该被当成有效的发布信息：\(body)")
        }
    }

    func testOnlyWebPagesAreAccepted() throws {
        let parsed = try UpdateCheck.parseLatestRelease(
            releaseJSON(tag: "v1.0.2", page: "file:///etc/passwd"))
        XCTAssertNil(parsed.page)

        let javascript = try UpdateCheck.parseLatestRelease(
            releaseJSON(tag: "v1.0.2", page: "javascript:alert(1)"))
        XCTAssertNil(javascript.page)
    }

    func testNewerTagBecomesAnUpdateOffer() async {
        let outcome = await UpdateCheck.evaluate(current: "1.0.1") { [self] _ in
            (releaseJSON(tag: "v1.0.2"), response(200))
        }
        XCTAssertEqual(outcome, .updateAvailable(
            latest: "1.0.2",
            page: URL(string: "https://github.com/qingxingLi/flashfind/releases/tag/v1.0.2")))
    }

    func testSameTagStaysUpToDate() async {
        let outcome = await UpdateCheck.evaluate(current: "1.0.1") { [self] _ in
            (releaseJSON(tag: "v1.0.1"), response(200))
        }
        XCTAssertEqual(outcome, .upToDate(current: "1.0.1"))
    }

    func testDevBuildIsReportedAsIncomparableWithoutTouchingTheNetwork() async {
        let recorder = Recorder()
        let outcome = await UpdateCheck.evaluate(current: "开发构建") { _ in

            recorder.request = URLRequest(url: UpdateCheck.latestReleaseAPI)
            throw URLError(.badServerResponse)
        }
        XCTAssertEqual(outcome, .incomparable(current: "开发构建"))
        XCTAssertNil(recorder.request, "开发构建没有可比的版本号，不该发出请求")
    }

    func testRateLimitIsExplainedInsteadOfSwallowed() async {
        let outcome = await UpdateCheck.evaluate(current: "1.0.1") { [self] _ in
            (releaseJSON(tag: "v9.9.9"), response(403))
        }
        guard case .failed(let reason) = outcome else {
            return XCTFail("403 必须落到 failed，实际是 \(outcome)")
        }
        XCTAssertEqual(reason, UpdateCheck.Failure.httpStatus(403).text)
        XCTAssertTrue(reason.contains("频率"), "限流要说清楚是查询频率，不是网络问题：\(reason)")
        XCTAssertFalse(reason.contains("9.9.9"), "状态码不是 200 时，返回体里的版本号不能当结果")
    }

    func testTransportErrorIsReportedAsAFailure() async {
        let outcome = await UpdateCheck.evaluate(current: "1.0.1") { _ in
            throw URLError(.notConnectedToInternet)
        }
        guard case .failed(let reason) = outcome else {
            return XCTFail("网络错误必须落到 failed，实际是 \(outcome)")
        }
        XCTAssertTrue(reason.hasPrefix("连不上 GitHub"), reason)
    }

    func testNonHTTPResponseIsAFailure() async {
        let outcome = await UpdateCheck.evaluate(current: "1.0.1") { _ in
            (Data(), URLResponse(url: UpdateCheck.latestReleaseAPI,
                                 mimeType: nil,
                                 expectedContentLength: 0,
                                 textEncodingName: nil))
        }
        guard case .failed = outcome else {
            return XCTFail("没有状态码就不能当成查成功，实际是 \(outcome)")
        }
    }

    func testRequestLooksLikeAnAppAndSkipsTheCache() async throws {
        let recorder = Recorder()
        _ = await UpdateCheck.evaluate(current: "1.0.1") { [self] request in
            recorder.request = request
            return (releaseJSON(tag: "v1.0.1"), response(200))
        }
        let request = try XCTUnwrap(recorder.request)
        XCTAssertEqual(request.url, UpdateCheck.latestReleaseAPI)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "FlashFind/1.0.1",
                       "GitHub 要求带 User-Agent，缺了直接 403")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
    }

    func testEndpointPointsAtThePublicRepository() {
        XCTAssertEqual(UpdateCheck.repository, "qingxingLi/flashfind")
        XCTAssertEqual(UpdateCheck.latestReleaseAPI.host, "api.github.com")
        XCTAssertEqual(UpdateCheck.latestReleaseAPI.path,
                       "/repos/qingxingLi/flashfind/releases/latest")
        XCTAssertEqual(UpdateCheck.releasesPage.absoluteString,
                       "https://github.com/qingxingLi/flashfind/releases")
        XCTAssertEqual(UpdateCheck.latestReleaseAPI.scheme, "https")
    }

    func testMessagesExplainEachOutcome() {
        XCTAssertEqual(UpdateCheckText.message(for: .upToDate(current: "1.0.1")),
                       "已是最新版本（1.0.1）。")
        XCTAssertEqual(UpdateCheckText.message(for: .updateAvailable(latest: "1.0.2", page: nil)),
                       "有新版本 1.0.2 可以下载。")
        XCTAssertEqual(UpdateCheckText.message(for: .incomparable(current: "开发构建")),
                       "当前是开发构建，没有可比较的版本号。")
        XCTAssertEqual(UpdateCheckText.message(for: .failed(reason: "断网了")),
                       "检查失败：断网了")
    }

    func testButtonSaysWhatItIsDoing() {
        XCTAssertEqual(UpdateCheckText.button(checking: false), "检查更新")
        XCTAssertEqual(UpdateCheckText.button(checking: true), "正在检查…")
    }

    func testOnlyActionableOutcomesGetALink() {
        XCTAssertNil(UpdateCheckText.linkTitle(for: .upToDate(current: "1.0.1")))
        XCTAssertNil(UpdateCheckText.linkTitle(for: .incomparable(current: "开发构建")))
        XCTAssertEqual(UpdateCheckText.linkTitle(for: .updateAvailable(latest: "1.0.2", page: nil)),
                       "前往下载")
        XCTAssertEqual(UpdateCheckText.linkTitle(for: .failed(reason: "断网了")), "打开发布页")

        XCTAssertNil(UpdateCheckText.link(for: .upToDate(current: "1.0.1")))
        XCTAssertNil(UpdateCheckText.link(for: .incomparable(current: "开发构建")))

        let page = URL(string: "https://github.com/qingxingLi/flashfind/releases/tag/v1.0.2")!
        XCTAssertEqual(UpdateCheckText.link(for: .updateAvailable(latest: "1.0.2", page: page)), page)
        XCTAssertEqual(UpdateCheckText.link(for: .updateAvailable(latest: "1.0.2", page: nil)),
                       UpdateCheck.releasesPage,
                       "返回体没给页面时退回发版列表，那里一定有这一版")
        XCTAssertEqual(UpdateCheckText.link(for: .failed(reason: "断网了")),
                       UpdateCheck.releasesPage,
                       "查不成也要让用户能自己去看")
    }
}
