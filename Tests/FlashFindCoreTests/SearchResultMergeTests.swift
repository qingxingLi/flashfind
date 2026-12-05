import XCTest
@testable import FlashFindCore

final class SearchResultMergeTests: XCTestCase {

    private func row(_ id: String, _ name: String, rank: Int = 3,
                     path: String? = nil, localURL: URL? = nil) -> SearchResult {
        var r = SearchResult(id: id, name: name, relativePath: path ?? "/共享/\(name)",
                             sourceID: "nas_x", sourceName: "测试 NAS",
                             kind: "file", size: nil, localURL: localURL, rank: rank)
        r.modifiedDate = Date(timeIntervalSince1970: 1_793_000_000)
        return r
    }

    func testEmptyIncomingKeepsArrayUntouched() {
        let existing = [row("b", "b.pdf"), row("a", "a.pdf", rank: 1)]
        let merged = SearchResultMerge.apply(existing: existing, incoming: [])
        XCTAssertEqual(merged.map(\.id), existing.map(\.id), "空批次不该改变任何东西")
    }

    func testNewRowsAreSortedByRankThenName() {
        let existing = [row("x", "zeta.pdf", rank: 3)]
        let merged = SearchResultMerge.apply(existing: existing, incoming: [
            row("b", "beta.pdf", rank: 3),
            row("a", "alpha.pdf", rank: 1),
            row("c", "alpha.pdf", rank: 2)
        ])
        XCTAssertEqual(merged.map(\.id), ["a", "c", "b", "x"])
    }

    func testDuplicateIDReplacesInsteadOfAppending() {
        let existing = [row("a", "a.pdf"), row("b", "b.pdf")]
        let merged = SearchResultMerge.apply(existing: existing, incoming: [row("a", "a.pdf")])
        XCTAssertEqual(merged.count, 2, "同 id 只能有一条")
        XCTAssertEqual(merged.map(\.id), ["a", "b"], "纯替换不该改变顺序")
    }

    func testMetadataFillInDoesNotReorder() {
        let local = URL(fileURLWithPath: "/Volumes/共享/a.pdf")
        let existing = [row("a", "a.pdf", rank: 1), row("b", "b.pdf", rank: 3), row("c", "c.pdf", rank: 3)]
        var filled = existing[2]
        filled.localURL = local
        filled.openTarget = .mountedFile(local)
        filled.canOpen = true
        let merged = SearchResultMerge.apply(existing: existing, incoming: [filled])
        XCTAssertEqual(merged.map(\.id), ["a", "b", "c"], "只补字段，顺序必须原样")
        XCTAssertEqual(merged[2].localURL, local, "补上的字段要真的写进去")
        XCTAssertTrue(merged[2].canOpen)
    }

    func testRenamedRowIsResorted() {
        let existing = [row("a", "aaa.pdf", rank: 3), row("b", "mmm.pdf", rank: 3)]
        let renamed = row("a", "zzz.pdf", rank: 3)
        let merged = SearchResultMerge.apply(existing: existing, incoming: [renamed])
        XCTAssertEqual(merged.map(\.id), ["b", "a"], "改名后要按新名字重排")
    }

    func testMergingInBatchesEqualsSingleSort() {
        var rows: [SearchResult] = []
        for i in 0..<300 {
            rows.append(row("id-\(i)", "报告-\(i % 37).pdf", rank: i % 5))
        }
        var state = 20261027
        func nextRandom(_ bound: Int) -> Int {
            state = (state &* 1103515245 &+ 12345) & 0x7FFF_FFFF
            return state % bound
        }
        var shuffled = rows
        for i in stride(from: shuffled.count - 1, to: 0, by: -1) {
            shuffled.swapAt(i, nextRandom(i + 1))
        }

        let expected = shuffled.sorted(by: SearchResultMerge.precedes).map(\.id)
        var accumulated: [SearchResult] = []
        var offset = 0
        while offset < shuffled.count {
            let size = 1 + nextRandom(17)
            let slice = Array(shuffled[offset..<min(offset + size, shuffled.count)])
            accumulated = SearchResultMerge.apply(existing: accumulated, incoming: slice)
            offset += size
        }
        XCTAssertEqual(accumulated.map(\.id), expected)
    }

    func testTieBreakIsDeterministic() {
        let ties = [row("c", "同名.pdf"), row("a", "同名.pdf"), row("b", "同名.pdf")]
        let once = SearchResultMerge.apply(existing: [], incoming: ties).map(\.id)
        let twice = SearchResultMerge.apply(existing: [], incoming: ties.reversed()).map(\.id)
        XCTAssertEqual(once, ["a", "b", "c"], "同 rank 同名按 id 定序")
        XCTAssertEqual(twice, once, "同一份数据的两种到货顺序必须得到同一个次序")
    }
}
