import Foundation
import XCTest
@testable import RSSCore

final class HeadlinePagingTests: XCTestCase {
    private let time = Date(timeIntervalSinceReferenceDate: 5000)

    func testPagesAreFourItemsAndDoNotWrap() {
        let batch = makeBatch(10)
        XCTAssertEqual(batch.page(at: 0).items.map(\.headline.title), ["0", "1", "2", "3"])
        XCTAssertFalse(batch.page(at: 0).hasPrevious)
        XCTAssertTrue(batch.page(at: 0).hasNext)
        XCTAssertEqual(batch.page(at: 1).items.map(\.headline.title), ["4", "5", "6", "7"])
        XCTAssertEqual(batch.page(at: 2).items.map(\.headline.title), ["8", "9"])
        XCTAssertTrue(batch.page(at: 2).hasPrevious)
        XCTAssertFalse(batch.page(at: 2).hasNext)
        XCTAssertEqual(batch.page(at: .max).index, 2)
        XCTAssertEqual(batch.page(at: .min).index, 0)
    }

    func testAnEmptyBatchDisablesBothArrows() {
        let page = makeBatch(0).page(at: 81)
        XCTAssertEqual(page.index, 0)
        XCTAssertEqual(page.count, 0)
        XCTAssertFalse(page.hasPrevious)
        XCTAssertFalse(page.hasNext)
    }

    func testNextAndBackSurviveReloadAndLeaveTheFeedTimerAlone() throws {
        let batch = makeBatch(13)
        var state = HeadlinePagingState()
        XCTAssertTrue(state.takeRefreshRequest(at: time))
        state.recordRefresh(batch, at: time)
        let due = state.nextRefresh
        state.move(.next, in: batch)
        let saved = try JSONEncoder().encode(state)
        state = try JSONDecoder().decode(HeadlinePagingState.self, from: saved)
        XCTAssertEqual(state.position, 1)
        XCTAssertFalse(state.takeRefreshRequest(at: time.addingTimeInterval(2)))
        XCTAssertEqual(state.nextRefresh, due)
        state.move(.previous, in: batch)
        state.move(.previous, in: batch)
        XCTAssertEqual(state.position, 0)
    }

    func testAnArrowStillUsesCacheWhenAnOrdinaryRefreshIsDue() {
        let batch = makeBatch(9)
        var state = HeadlinePagingState()
        state.recordRefresh(batch, at: time)
        let overdue = time.addingTimeInterval(60 * 60)
        state.move(.next, in: batch)
        XCTAssertFalse(state.takeRefreshRequest(at: overdue))
        XCTAssertEqual(state.nextRefresh, time.addingTimeInterval(45 * 60))
        XCTAssertTrue(state.takeRefreshRequest(at: overdue))
        XCTAssertEqual(state.position, 1)
    }

    func testStaleArrowWithMissingCacheStillDoesNotTriggerAFetch() {
        let empty = makeBatch(0)
        var state = HeadlinePagingState()
        state.move(.next, in: empty)
        XCTAssertEqual(state.position, 0)
        XCTAssertFalse(state.takeRefreshRequest(at: time))
        XCTAssertTrue(state.takeRefreshRequest(at: time))
    }

    func testAWidgetUpgradeCanRefreshBrandingWithoutLosingThePage() {
        let batch = makeBatch(12)
        var state = HeadlinePagingState()
        state.recordRefresh(batch, at: time)
        state.move(.next, in: batch)
        state.markRefreshDue()
        XCTAssertFalse(state.takeRefreshRequest(at: time))
        XCTAssertTrue(state.takeRefreshRequest(at: time))
        XCTAssertEqual(state.position, 1)
    }

    func testRefreshKeepsPageWhenAvailableAndClampsAFormerLastPage() {
        var state = HeadlinePagingState()
        let batch = makeBatch(14)
        state.recordRefresh(batch, at: time)
        for _ in 0...5 { state.move(.next, in: batch) }
        XCTAssertEqual(state.position, 3)
        state.recordRefresh(batch, at: time.addingTimeInterval(30))
        XCTAssertEqual(state.position, 3)
        state.recordRefresh(makeBatch(9), at: time.addingTimeInterval(60))
        XCTAssertEqual(state.position, 2)
    }

    private func makeBatch(_ count: Int) -> HeadlineBatch {
        let items = (0..<count).map { number in
            CardHeadline(headline: Headline(title: String(number), source: "Paper",
                url: URL(string: "https://paper.example/\(number)")!, published: nil, thumbnailURL: nil))
        }
        return HeadlineBatch(items: items, updatedAt: time, usingCache: false)
    }
}
