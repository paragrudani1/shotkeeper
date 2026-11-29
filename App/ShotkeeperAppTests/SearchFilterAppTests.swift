import AppKit
import ShotkeeperCore
import XCTest
@testable import Shotkeeper

/// The date filter in the panel: key routing while the picker is open and the VoiceOver announcements. The rules are
/// core's (`SearchDatePickerTests`); this checks the app performs them.
@MainActor
final class SearchDateFilterAppTests: XCTestCase {
    private func makeController() -> (SearchPanelController, LockedValue<[ScreenshotQuery]>) {
        let queries = LockedValue<[ScreenshotQuery]>([])
        let controller = SearchPanelController(model: SearchViewModel(debounce: .zero) { query, _, _, _ in
            queries.withValue { $0.append(query) }
            return ScreenshotSearchResult(rows: [], matchCount: 0, totalCount: 5)
        })
        return (controller, queries)
    }

    func testCommandDArrowsAndReturnChooseADate() async {
        let (controller, queries) = makeController()
        XCTAssertTrue(controller.handle(.dateFilter))
        XCTAssertNotNil(controller.model.state.datePicker)
        for _ in 0..<3 { XCTAssertTrue(controller.handle(.down)) }
        XCTAssertTrue(controller.handle(.open))
        await controller.model.waitForPendingSearch()
        XCTAssertNil(controller.model.state.datePicker)
        XCTAssertEqual(queries.value.last, ScreenshotQuery(date: .last7Days))
    }

    func testOtherKeysAreIgnoredWhileThePickerIsOpen() {
        let (controller, _) = makeController()
        _ = controller.handle(.dateFilter)
        XCTAssertTrue(controller.handle(.chip(.receipt)), "consumed, so the field doesn't see it")
        XCTAssertEqual(controller.model.state.chip, .all)
        XCTAssertFalse(controller.handle(.copyImage), "⌘C never copies the image behind the picker")
        XCTAssertTrue(controller.handle(.dateFilter), "⌘D again closes it")
        XCTAssertNil(controller.model.state.datePicker)
        XCTAssertFalse(controller.handle(.deleteBackward), "with the picker closed ⌫ deletes in the field")
    }

    func testCustomRangeLeavesArrowsAndDeleteToTheDateFields() async {
        let (controller, queries) = makeController()
        _ = controller.handle(.dateFilter)
        controller.model.chooseDate(.customRange)
        XCTAssertFalse(controller.handle(.down), "↑/↓ change the focused date field")
        XCTAssertFalse(controller.handle(.deleteBackward), "⌫ edits the date field")
        controller.model.setCustomRange(from: CalendarDay(year: 2026, month: 10, day: 3),
                                        through: CalendarDay(year: 2026, month: 10, day: 17))
        XCTAssertTrue(controller.handle(.open), "↩ is Apply")
        await controller.model.waitForPendingSearch()
        XCTAssertEqual(queries.value.last?.date, .days(from: CalendarDay(year: 2026, month: 10, day: 3),
                                                       through: CalendarDay(year: 2026, month: 10, day: 17)))
    }

    func testEscClosesThePickerThenClearsThenClosesThePanel() {
        let (controller, _) = makeController()
        controller.show()
        controller.model.chooseDateForTest(.today)
        _ = controller.handle(.dateFilter)
        XCTAssertTrue(controller.handle(.close))
        XCTAssertNil(controller.model.state.datePicker)
        XCTAssertEqual(controller.model.state.date, .today, "closing the picker changes nothing")
        XCTAssertTrue(controller.isVisible)
        XCTAssertTrue(controller.handle(.close))
        XCTAssertNil(controller.model.state.date)
        XCTAssertTrue(controller.isVisible)
        XCTAssertTrue(controller.handle(.close))
        XCTAssertFalse(controller.isVisible)
    }

    func testHidingThePanelClosesThePickerAndKeepsTheDate() {
        let (controller, _) = makeController()
        controller.show()
        controller.model.chooseDateForTest(.yesterday)
        _ = controller.handle(.dateFilter)
        controller.hide()
        XCTAssertNil(controller.model.state.datePicker)
        XCTAssertEqual(controller.model.state.date, .yesterday)
    }

    func testClearingAnnounces() {
        let (controller, _) = makeController()
        var said: [String] = []
        controller.model.announce = { said.append($0) }
        controller.model.chooseDateForTest(.today)
        controller.model.clearDate()
        controller.model.chooseDateForTest(.today)
        _ = controller.handle(.dateFilter)
        _ = controller.handle(.deleteBackward)
        controller.model.chooseDateForTest(.today)
        controller.model.clearFilters()
        controller.model.setText("receipt")
        _ = controller.handle(.close)
        controller.model.setText("receipt")
        controller.model.clearSearch()
        XCTAssertEqual(said, ["Date cleared", "Date cleared", "Filters cleared", "Search cleared", "Search cleared"])
    }

    /// Spec story 5: with the panel open over midnight, "today" moves to the new day. The model's clock and sleep are
    /// injected: the first wait ends, with the clock moved past midnight, once the panel's first search has run (as it
    /// would 30 s before midnight); the next one waits until hidden. Without that order the opening search and the
    /// midnight search ran at the same time, and `searchedAt` held them in whichever order they finished
    /// (CI run 46199183050, 2026-11-28).
    func testAnOpenPanelSearchesAgainAtLocalMidnight() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let beforeMidnight = ISO8601DateFormatter().date(from: "2026-11-28T22:59:30Z")!  // 23:59:30 in Berlin
        let afterMidnight = beforeMidnight.addingTimeInterval(31)
        let clock = LockedValue(beforeMidnight)
        let waits = LockedValue<[Duration]>([])
        let searchedAt = LockedValue<[Date]>([])
        let (secondWait, secondWaitStarted) = AsyncStream<Void>.makeStream()
        let (cancelled, cancelledContinuation) = AsyncStream<Void>.makeStream()
        let (firstSearch, firstSearchRan) = AsyncStream<Void>.makeStream()
        let model = SearchViewModel(
            debounce: .zero, now: { clock.value }, time: TimeLabel(calendar: calendar),
            sleep: { duration in
                let count = waits.withValue { $0.append(duration); return $0.count }
                if count == 1 {
                    var ran = firstSearch.makeAsyncIterator()
                    _ = await ran.next()
                    clock.value = afterMidnight
                    return
                }
                secondWaitStarted.yield()
                do { try await Task.sleep(for: .seconds(3600)) } catch {
                    cancelledContinuation.yield()
                    throw error
                }
            },
            search: { _, _, now, _ in
                searchedAt.withValue { $0.append(now) }
                firstSearchRan.yield()
                return ScreenshotSearchResult(rows: [], matchCount: 0, totalCount: 5)
            })
        model.chooseDateForTest(.today)
        model.refresh()  // the panel is shown
        var started = secondWait.makeAsyncIterator()
        _ = await started.next()
        await model.waitForPendingSearch()

        XCTAssertEqual(waits.value.first, .seconds(30), "until 00:00 in the model's calendar")
        XCTAssertEqual(searchedAt.value, [beforeMidnight, afterMidnight],
                       "the panel searched when shown, then again after midnight with the new day")
        XCTAssertEqual(model.state.now, afterMidnight, "the date wording follows the new day too")
        XCTAssertEqual(model.state.date, .today, "the filter is unchanged; only the day it means moved")
        XCTAssertEqual(waits.value.count, 2, "it waits for the next midnight again")

        model.windowHidden()
        var stopped = cancelled.makeAsyncIterator()
        _ = await stopped.next()
        let searches = searchedAt.value.count
        await model.waitForPendingSearch()
        XCTAssertEqual(searchedAt.value.count, searches, "hidden: no more searches at midnight")
    }

    /// The race behind CI run 46199183050: the opening search is still running when midnight passes. Here it is held
    /// until the midnight search has answered, so it finishes last. Its answer is stale (yesterday as "today") and is
    /// never shown: the midnight search replaced it.
    func testAnOpeningSearchThatFinishesAfterTheMidnightSearchIsNotShown() async {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        let beforeMidnight = ISO8601DateFormatter().date(from: "2026-11-28T22:59:30Z")!  // 23:59:30 in Berlin
        let afterMidnight = beforeMidnight.addingTimeInterval(31)
        let clock = LockedValue(beforeMidnight)
        let finished = LockedValue<[Date]>([])
        let midnightSearchAnswered = DispatchSemaphore(value: 0)
        let (secondWait, secondWaitStarted) = AsyncStream<Void>.makeStream()
        let model = SearchViewModel(
            debounce: .zero, now: { clock.value }, time: TimeLabel(calendar: calendar),
            sleep: { _ in
                if clock.value == beforeMidnight { clock.value = afterMidnight; return }
                secondWaitStarted.yield()
                try await Task.sleep(for: .seconds(3600))
            },
            search: { _, _, now, _ in
                if now == beforeMidnight {
                    // A backstop only: the midnight search runs on another thread and signals at once.
                    _ = midnightSearchAnswered.wait(timeout: .now() + 10)
                    finished.withValue { $0.append(now) }
                    return ScreenshotSearchResult(rows: [], matchCount: 0, totalCount: 1)
                }
                finished.withValue { $0.append(now) }
                midnightSearchAnswered.signal()
                return ScreenshotSearchResult(rows: [], matchCount: 0, totalCount: 2)
            })
        model.chooseDateForTest(.today)
        model.refresh()
        var started = secondWait.makeAsyncIterator()
        _ = await started.next()
        await model.waitForPendingSearch()
        XCTAssertEqual(model.state.totalCount, 2, "the midnight search's answer is shown")
        // The held search answers right after the signal; the main actor stays free, so a stale answer would land here.
        let staleShown = await model.waitForSearch(timeout: .milliseconds(500)) { $0.totalCount == 1 }

        XCTAssertFalse(staleShown, "the opening search's answer is never shown")
        XCTAssertEqual(finished.value, [afterMidnight, beforeMidnight], "the opening search finished last")
        XCTAssertEqual(model.state.totalCount, 2)
        XCTAssertEqual(model.state.now, afterMidnight)
        model.windowHidden()
    }
}

extension SearchViewModel {
    /// Sets a date through the picker, as a click would.
    func chooseDateForTest(_ option: DatePickerOption) {
        if state.datePicker == nil { toggleDatePicker() }
        chooseDate(option)
    }
}
