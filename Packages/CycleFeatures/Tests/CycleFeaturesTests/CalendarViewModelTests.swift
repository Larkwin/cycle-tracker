// CalendarViewModel and CalendarContent (task 8.6; design.md, "UI > Screens >
// Calendar", calendar marks and Property 19; Req 2.4, 2.5, 5.1 to 5.5).
//
// Most tests build `LogState`s directly; the ones about navigation and live
// updates run the view model on a real encrypted GRDBLogStore.
import CycleCore
import CycleFeatures
import CycleStore
import Foundation
import XCTest

@MainActor
final class CalendarViewModelTests: XCTestCase {
    /// Wednesday 11 November 2026, as in the mockups.
    private let today = LocalDayCalendar.day(year: 2026, month: 11, day: 11)
    private let london = TimeZone(identifier: "Europe/London")!

    private func day(_ year: Int, _ month: Int, _ day: Int) -> LocalDay {
        LocalDayCalendar.day(year: year, month: month, day: day)
    }

    private func calendar(firstWeekday: Int, locale: String = "en_GB") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: locale)
        calendar.firstWeekday = firstWeekday
        return calendar
    }

    private var sundayFirst: Calendar { calendar(firstWeekday: 1) }
    private var mondayFirst: Calendar { calendar(firstWeekday: 2) }

    /// Bleeds of `length` days from each start, and a pain value on each of
    /// `otherEntries`.
    private func makeLog(bleeds: [(start: LocalDay, length: Int)], otherEntries: [LocalDay] = [],
                         pauses: [PauseSpan] = [], word: String? = nil) -> RawLog {
        var days: [LocalDay: DayEntry] = [:]
        for bleed in bleeds {
            for day in bleed.start..<(bleed.start + bleed.length) {
                days[day] = DayEntry(bleed: Bleed(flow: .medium))
            }
        }
        for day in otherEntries {
            var entry = days[day] ?? DayEntry()
            entry.pain = .mild
            days[day] = entry
        }
        return RawLog(days: days, pauses: pauses, settings: StoredSettings(periodWord: word))
    }

    /// The design's sample: cycles of 28, 26 and 28 days, then the current
    /// cycle from 1 November with a five-day bleed, and other entries on a
    /// few days, today included. The prediction is 26 to 30 November.
    private func sampleLog(word: String? = nil, pauses: [PauseSpan] = []) -> RawLog {
        makeLog(bleeds: [(day(2026, 8, 11), 5), (day(2026, 9, 8), 4), (day(2026, 10, 4), 5), (day(2026, 11, 1), 5)],
                otherEntries: [day(2026, 10, 20), day(2026, 11, 3), day(2026, 11, 9), today],
                pauses: pauses, word: word)
    }

    /// Two full cycles (26 and 28 days), so the estimate is early and runs
    /// from 24 November to 2 December.
    private func earlyLog() -> RawLog {
        makeLog(bleeds: [(day(2026, 9, 8), 4), (day(2026, 10, 4), 5), (day(2026, 11, 1), 5)])
    }

    private func content(_ log: RawLog, today: LocalDay? = nil, month: CalendarMonth? = nil,
                         calendar: Calendar? = nil) -> CalendarContent {
        CalendarContent(state: LogState(log: log, today: today ?? self.today), month: month,
                        calendar: calendar ?? sundayFirst)
    }

    /// A running view model on a real store holding `log`'s bleeds and
    /// entries, with today fixed.
    private func openModel(_ setUp: (GRDBLogStore) async throws -> Void = { _ in },
                           calendar: Calendar? = nil) async throws -> (CalendarViewModel, GRDBLogStore) {
        let store = try makeEncryptedStore(self)
        try await setUp(store)
        let clock = TestClock(day: today, hour: 9, timeZone: london)
        let model = CalendarViewModel(store: store, clock: clock.dayClock, calendar: calendar ?? sundayFirst)
        let run = Task { await model.run() }
        addTeardownBlock { run.cancel() }
        let log = try await store.snapshot()
        try await waitUntil("the first state") { model.log.state?.log == log }
        return (model, store)
    }

    private func logBleeds(_ store: any LogStore, _ bleeds: [(start: LocalDay, length: Int)]) async throws {
        for bleed in bleeds {
            for day in bleed.start..<(bleed.start + bleed.length) {
                try await store.setBleed(day, flow: .medium)
            }
        }
    }

    // MARK: The grid follows the first weekday

    func testASundayFirstGridStartsNovember2026InTheFirstSlot() {
        let grid = content(sampleLog(), calendar: sundayFirst).grid
        XCTAssertEqual(grid.month, CalendarMonth(year: 2026, month: 11))
        XCTAssertEqual(grid.title, "November 2026")
        XCTAssertEqual(grid.weekdaySymbols, ["S", "M", "T", "W", "T", "F", "S"])
        XCTAssertEqual(grid.weeks.count, 5)
        XCTAssertEqual(grid.weeks[0].days.map { $0?.number }, ["1", "2", "3", "4", "5", "6", "7"])
        XCTAssertEqual(grid.weeks[4].days.map { $0?.number }, ["29", "30", nil, nil, nil, nil, nil])
        XCTAssertEqual(grid.days.map(\.day), Array(day(2026, 11, 1)...day(2026, 11, 30)))
    }

    func testAMondayFirstGridPutsSunday1NovemberInTheLastSlot() {
        let grid = content(sampleLog(), calendar: mondayFirst).grid
        XCTAssertEqual(grid.weekdaySymbols, ["M", "T", "W", "T", "F", "S", "S"])
        XCTAssertEqual(grid.weeks.count, 6)
        XCTAssertEqual(grid.weeks[0].days.map { $0?.number }, [nil, nil, nil, nil, nil, nil, "1"])
        XCTAssertEqual(grid.weeks[5].days.map { $0?.number }, ["30", nil, nil, nil, nil, nil, nil])
        XCTAssertTrue(grid.weeks.allSatisfy { $0.days.count == 7 })
    }

    /// Every day sits in the column of its weekday, for every first weekday,
    /// over several years including leap Februaries.
    func testEveryDaySitsUnderItsWeekdayForAnyFirstWeekday() {
        var foundation = Calendar(identifier: .gregorian)
        foundation.timeZone = TimeZone(identifier: "UTC")!
        let state = LogState(log: .empty, today: today)
        for firstWeekday in 1...7 {
            let calendar = calendar(firstWeekday: firstWeekday)
            // From 2020, with two leap Februaries, up to today's month, the
            // furthest forward with no prediction.
            var month = CalendarMonth(year: 2020, month: 1)
            while month <= CalendarMonth(year: 2026, month: 11) {
                XCTAssertEqual(CalendarContent.visibleMonth(chosen: month, state: state), month)
                let grid = CalendarContent(state: state, month: month, calendar: calendar).grid
                XCTAssertEqual(grid.days.count, month.dayCount)
                XCTAssertTrue(grid.weeks.allSatisfy { $0.days.count == 7 })
                XCTAssertFalse(grid.weeks.first!.days.allSatisfy { $0 == nil })
                XCTAssertFalse(grid.weeks.last!.days.allSatisfy { $0 == nil })
                for week in grid.weeks {
                    for (slot, cell) in week.days.enumerated() {
                        guard let cell else { continue }
                        let parts = LocalDayCalendar.components(of: cell.day)
                        let date = foundation.date(from: DateComponents(year: parts.year, month: parts.month, day: parts.day))!
                        XCTAssertEqual(foundation.component(.weekday, from: date), (slot + firstWeekday - 1) % 7 + 1,
                                       "\(month), first weekday \(firstWeekday), day \(parts.day)")
                    }
                }
                month = month.next
            }
        }
        XCTAssertEqual(CalendarMonth(year: 2028, month: 2).dayCount, 29)
        XCTAssertEqual(CalendarMonth(year: 2027, month: 2).dayCount, 28)
    }

    // MARK: Tapping (Req 2.4, 2.5, 5.3)

    func testTodayAndEarlierDaysAreTappableAndLaterDaysAreNot() {
        let content = content(sampleLog())
        for cell in content.grid.days {
            XCTAssertEqual(cell.isTappable, cell.day <= today, cell.number)
            XCTAssertEqual(cell.isToday, cell.day == today, cell.number)
        }
        let october = self.content(sampleLog(), month: CalendarMonth(year: 2026, month: 10)).grid
        XCTAssertTrue(october.days.allSatisfy(\.isTappable))
        XCTAssertFalse(october.days.contains(where: \.isToday))

        let december = self.content(earlyLog(), month: CalendarMonth(year: 2026, month: 12)).grid
        XCTAssertEqual(december.month, CalendarMonth(year: 2026, month: 12))
        XCTAssertFalse(december.days.contains(where: \.isTappable))
    }

    // MARK: Marks (Req 5.1, Property 19)

    func testEveryDayCarriesExactlyTheMarksOfTheCycleState() {
        for log in [sampleLog(), earlyLog(), makeLog(bleeds: [], otherEntries: [today - 3])] {
            let state = LogState(log: log, today: today)
            var seen: Set<CalendarMark> = []
            var month = CalendarMonth(year: 2026, month: 7)
            while month <= CalendarContent.latestMonth(for: state) {
                let grid = CalendarContent(state: state, month: month, calendar: sundayFirst).grid
                for cell in grid.days {
                    XCTAssertEqual(cell.marks, state.cycle.marks[cell.day] ?? [], "\(month) day \(cell.number)")
                    seen.formUnion(cell.marks)
                }
                month = month.next
            }
            XCTAssertEqual(seen, Set(state.cycle.marks.values.joined()))
        }
        // The sample month has all three marks and today.
        let november = content(sampleLog()).grid.days
        XCTAssertEqual(Set(november.flatMap(\.marks)), Set(CalendarMark.allCases))
        XCTAssertEqual(november.first { $0.isToday }?.marks, [.otherEntry])
        XCTAssertEqual(november.filter { $0.marks.contains(.predictedBleed) }.map(\.number), ["26", "27", "28", "29", "30"])
        XCTAssertEqual(november.filter { $0.marks.contains(.loggedBleed) }.map(\.number), ["1", "2", "3", "4", "5"])
    }

    /// Logging a bleed changes the marks and the history in the same
    /// published state, because both come from one `LogState` (Req 2.6, 2.8).
    func testLoggingABleedUpdatesMarksAndHistoryTogether() async throws {
        let (model, store) = try await openModel { store in
            try await self.logBleeds(store, [(self.day(2026, 9, 8), 4), (self.day(2026, 10, 4), 5),
                                             (self.day(2026, 11, 1), 5)])
        }
        let recorder = StateRecorder(model.log)
        defer { recorder.stop() }
        let before = try XCTUnwrap(model.content)
        XCTAssertEqual(before.history.count, 3)
        XCTAssertNil(before.grid.days.first { $0.isToday }?.marks.first)

        try await model.log.setBleed(on: today, flow: .light)
        try await waitUntil("today to show as logged") {
            model.content?.grid.days.first { $0.isToday }?.marks == [.loggedBleed]
        }
        let after = try XCTUnwrap(model.content)
        XCTAssertEqual(after.history.count, 4)
        XCTAssertEqual(after.history[0].start, today)
        XCTAssertTrue(after.history[0].isCurrent)
        XCTAssertEqual(after.history[1].length, 10)
        XCTAssertEqual(after.history[1].detail, "10 days · bleed 5 days")

        // Every state the calendar could have shown has marks and history
        // from the same derivation.
        XCTAssertFalse(recorder.values.isEmpty)
        for state in recorder.values {
            let content = CalendarContent(state: state, calendar: sundayFirst)
            XCTAssertEqual(content.history.map(\.start), state.cycle.cycles.map(\.start))
            for cell in content.grid.days {
                XCTAssertEqual(cell.marks, state.cycle.marks[cell.day] ?? [])
            }
        }

        try await store.clearBleed(today)
        try await waitUntil("the log to be undone") { model.content?.history.count == 3 }
        XCTAssertNil(model.content?.grid.days.first { $0.isToday }?.marks.first)
    }

    // MARK: History (Req 5.4)

    func testHistoryRowsGiveStartLengthAndBleedLengthNewestFirst() {
        let history = content(sampleLog()).history
        XCTAssertEqual(history.count, 4)
        XCTAssertEqual(history.map(\.start), [day(2026, 11, 1), day(2026, 10, 4), day(2026, 9, 8), day(2026, 8, 11)])
        XCTAssertEqual(history.map(\.length), [nil, 28, 26, 28])
        XCTAssertEqual(history.map(\.bleedLength), [5, 5, 4, 5])
        XCTAssertEqual(history.map(\.isCurrent), [true, false, false, false])

        let october = history[1]
        XCTAssertEqual(october.title, "4\u{00A0}Oct")
        XCTAssertEqual(october.detail, "28 days · bleed 5 days")
        XCTAssertEqual(october.segments, [CalendarBarSegment(kind: .bleed, days: 5), CalendarBarSegment(kind: .rest, days: 23)])
        XCTAssertEqual(october.barDays, 28)
        XCTAssertNil(october.note)
        XCTAssertFalse(october.isLeftOut)
        XCTAssertEqual(october.accessibilityLabel, "Started 4 October, 28 days, bleed 5 days")
        XCTAssertEqual(history[2].detail, "26 days · bleed 4 days")
    }

    func testOtherYearsShowTheYearAndOneDayIsSingular() {
        let log = makeLog(bleeds: [(day(2025, 12, 10), 1), (day(2026, 1, 7), 3)], word: "visitor")
        let history = content(log).history
        XCTAssertEqual(history[1].title, "10\u{00A0}Dec\u{00A0}2025")
        XCTAssertEqual(history[1].detail, "28 days · visitor 1 day")
        XCTAssertEqual(history[1].accessibilityLabel, "Started 10 December 2025, 28 days, visitor 1 day")
        XCTAssertEqual(history[0].title, "7\u{00A0}Jan · this cycle")
    }

    func testTheCurrentCycleRowEndsInADashedRunUpToThePredictedStart() throws {
        let state = LogState(log: sampleLog(), today: today)
        guard case .estimate(let range, false, false) = state.cycle.prediction else {
            return XCTFail("expected a plain estimate, got \(state.cycle.prediction)")
        }
        XCTAssertEqual(range, day(2026, 11, 26)...day(2026, 11, 30))

        let row = CalendarContent(state: state, calendar: sundayFirst).history[0]
        XCTAssertTrue(row.isCurrent)
        XCTAssertEqual(row.cycleDay, 11)
        XCTAssertEqual(row.title, "1\u{00A0}Nov · this cycle")
        XCTAssertEqual(row.detail, "day 11 · bleed 5 days")
        // 5 bleed days, 6 more up to today, then 14 days up to 25 November.
        XCTAssertEqual(row.segments, [CalendarBarSegment(kind: .bleed, days: 5), CalendarBarSegment(kind: .rest, days: 6),
                                      CalendarBarSegment(kind: .predicted, days: 14)])
        XCTAssertEqual(row.barDays, range.lowerBound - row.start)
        XCTAssertEqual(row.accessibilityLabel,
                       "This cycle, started 1 November, day 11, bleed 5 days, next bleed predicted from 26 November")
    }

    func testTheCurrentCycleRowHasNoDashedRunWithoutAPrediction() {
        // Paused: no prediction (Req 4.7).
        let paused = content(sampleLog(pauses: [PauseSpan(from: today - 2)])).history[0]
        XCTAssertEqual(paused.segments, [CalendarBarSegment(kind: .bleed, days: 5), CalendarBarSegment(kind: .rest, days: 6)])
        XCTAssertEqual(paused.accessibilityLabel, "This cycle, started 1 November, day 11, bleed 5 days")

        // Later than usual: the range has passed, so nothing is ahead.
        let later = content(sampleLog(), today: day(2026, 12, 9))
        guard case .later = LogState(log: sampleLog(), today: day(2026, 12, 9)).cycle.prediction else {
            return XCTFail("expected later than usual")
        }
        XCTAssertEqual(later.history[0].segments.map(\.kind), [.bleed, .rest])
        XCTAssertEqual(later.history[0].detail, "day 39 · bleed 5 days")

        // In the middle of the bleed.
        let bleeding = content(sampleLog(), today: day(2026, 11, 3)).history[0]
        XCTAssertEqual(bleeding.segments.map(\.kind), [.bleed, .predicted])
        XCTAssertEqual(bleeding.segments.first?.days, 3)
    }

    /// Cycles outside 10 to 90 days or overlapping a pause are real history,
    /// so they are listed, with a note (Req 5.4, 4.8).
    func testCyclesThatPredictionsLeaveOutAreListedWithANote() {
        let a = day(2025, 1, 6)
        let log = makeLog(bleeds: [(a, 4), (a + 8, 3), (a + 8 + 95, 5), (a + 8 + 95 + 30, 5), (a + 8 + 95 + 30 + 29, 4)],
                          pauses: [PauseSpan(from: a + 8 + 95 + 10, to: a + 8 + 95 + 12)])
        let history = content(log, today: a + 8 + 95 + 30 + 29 + 3).history
        XCTAssertEqual(history.map(\.length), [nil, 29, 30, 95, 8])
        XCTAssertEqual(history.map(\.isLeftOut), [false, false, true, true, true])
        XCTAssertEqual(history.map(\.note), [nil, nil, "Not counted in predictions or insights",
                                             "Not counted in predictions or insights",
                                             "Not counted in predictions or insights"])
        XCTAssertTrue(history[3].accessibilityLabel.hasSuffix(", 95 days, bleed 3 days. Not counted in predictions or insights"))
        // The scale follows the only counted cycle (29 days), so the 95-day
        // bar does not shrink the others; it is cut at the row's end instead.
        XCTAssertEqual(history.scaleDays, 29)
        let cut = CalendarBarLayout.layout(history[3].segments, availableWidth: 300, scaleDays: history.scaleDays)
        XCTAssertTrue(cut.isCut)
        XCTAssertFalse(CalendarBarLayout.layout(history[1].segments, availableWidth: 300, scaleDays: history.scaleDays).isCut)
    }

    func testALongHistoryIsCompleteAndTheOldestRowIsReachable() {
        // 600 cycles of 25 to 34 days: about 49 years.
        var starts: [LocalDay] = [today - 4]
        for index in 0..<599 { starts.insert(starts[0] - (25 + index % 10), at: 0) }
        let log = makeLog(bleeds: starts.map { ($0, 4) })
        let history = content(log).history
        XCTAssertEqual(history.count, 600)
        XCTAssertEqual(history.starts, Array(starts.reversed()))
        let oldest = history[history.count - 1]
        XCTAssertEqual(oldest.start, starts[0])
        XCTAssertEqual(oldest.length, starts[1] - starts[0])
        XCTAssertTrue(oldest.title.hasSuffix(String(LocalDayCalendar.components(of: starts[0]).year)))
        XCTAssertEqual(history.scaleDays, 34)
    }

    func testAnEmptyHistoryHasNoRows() {
        let content = content(.empty)
        XCTAssertTrue(content.history.isEmpty)
        XCTAssertTrue(content.grid.days.allSatisfy { $0.marks.isEmpty })
    }

    // MARK: Bars

    func testBarsShareOneScaleAndLongBarsAreCut() {
        XCTAssertEqual(CalendarBarLayout.pointsPerDay(availableWidth: 320, scaleDays: 28), 10.7)
        XCTAssertEqual(CalendarBarLayout.pointsPerDay(availableWidth: 320, scaleDays: 40), 8)
        XCTAssertEqual(CalendarBarLayout.scaleDays(longestCountedCycle: 31), 31)
        XCTAssertEqual(CalendarBarLayout.scaleDays(longestCountedCycle: 200), 90)
        XCTAssertEqual(CalendarBarLayout.scaleDays(longestCountedCycle: nil), 28)

        let typical = CalendarBarLayout.layout([CalendarBarSegment(kind: .bleed, days: 5), CalendarBarSegment(kind: .rest, days: 23)],
                                               availableWidth: 320, scaleDays: 28)
        XCTAssertFalse(typical.isCut)
        XCTAssertEqual(typical.widths[0], 53.5, accuracy: 0.001)
        XCTAssertEqual(typical.widths[1], 246.1, accuracy: 0.001)

        let long = CalendarBarLayout.layout([CalendarBarSegment(kind: .bleed, days: 6), CalendarBarSegment(kind: .rest, days: 174)],
                                            availableWidth: 270, scaleDays: 90)
        XCTAssertTrue(long.isCut)
        XCTAssertEqual(long.widths[0], 18, accuracy: 0.001)
        XCTAssertEqual(long.widths.reduce(0, +), 270, accuracy: 0.001)

        // The sample's counted cycles run 26 to 28 days. A current cycle on
        // day 39 is longer than the scale, so its bar is cut.
        XCTAssertEqual(content(sampleLog()).history.scaleDays, 28)
        let longCurrent = content(sampleLog(), today: day(2026, 12, 9)).history
        XCTAssertEqual(longCurrent.scaleDays, 28)
        XCTAssertTrue(CalendarBarLayout.layout(longCurrent[0].segments, availableWidth: 300, scaleDays: 28).isCut)
        // With nothing counted yet, the scale is 28 days.
        XCTAssertEqual(content(makeLog(bleeds: [(day(2026, 11, 1), 5)])).history.scaleDays, 28)
    }

    // MARK: Navigation (Req 5.5)

    func testNavigationGoesBackManyYearsWithoutALimit() async throws {
        let (model, _) = try await openModel { store in
            try await self.logBleeds(store, [(self.day(2026, 11, 1), 5)])
        }
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 11))
        for _ in 0..<(12 * 30) { model.showPreviousMonth() }
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 1996, month: 11))
        let grid = try XCTUnwrap(model.content?.grid)
        XCTAssertEqual(grid.title, "November 1996")
        XCTAssertEqual(grid.days.count, 30)
        XCTAssertTrue(grid.days.allSatisfy(\.isTappable))
        // 1 November 1996 was a Friday.
        XCTAssertEqual(grid.weeks[0].days.firstIndex { $0 != nil }, 5)

        model.showMonth(CalendarMonth(year: 1900, month: 2))
        XCTAssertEqual(model.content?.grid.days.count, 28)
        XCTAssertEqual(model.content?.previousMonth.title, "January 1900")
        model.showMonth(CalendarMonth(year: 2000, month: 2))
        XCTAssertEqual(model.content?.grid.days.count, 29)

        model.showCurrentMonth()
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 11))
    }

    func testForwardNavigationStopsAtTheMonthHoldingThePredictedRange() async throws {
        let (model, store) = try await openModel { store in
            try await self.logBleeds(store, [(self.day(2026, 9, 8), 4), (self.day(2026, 10, 4), 5),
                                             (self.day(2026, 11, 1), 5)])
        }
        guard case .estimate(let range, true, false)? = model.log.state?.cycle.prediction else {
            return XCTFail("expected an early estimate")
        }
        XCTAssertEqual(range, day(2026, 11, 24)...day(2026, 12, 2))

        XCTAssertTrue(model.canShowNextMonth)
        XCTAssertEqual(model.content?.nextMonth.accessibilityLabel, "Next month, December 2026")
        model.showNextMonth()
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 12))
        XCTAssertFalse(model.canShowNextMonth)
        XCTAssertEqual(model.content?.canShowNextMonth, false)
        let december = try XCTUnwrap(model.content?.grid)
        XCTAssertEqual(december.days.filter { $0.marks.contains(.predictedBleed) }.map(\.number), ["1", "2"])
        model.showNextMonth()
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 12))
        model.showMonth(CalendarMonth(year: 2030, month: 1))
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 12))

        // Pausing removes the prediction, so December is out of reach and the
        // calendar falls back to today's month.
        try await store.startPause(on: today)
        try await waitUntil("the pause to arrive") { model.log.state?.log.pauses.isEmpty == false }
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 11))
        XCTAssertFalse(model.canShowNextMonth)
        XCTAssertEqual(model.content?.previousMonth.accessibilityLabel, "Previous month, October 2026")
    }

    func testWithNoPredictionTheCalendarStopsAtTodaysMonth() async throws {
        let (model, _) = try await openModel()
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 11))
        XCTAssertFalse(model.canShowNextMonth)
        model.showNextMonth()
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 11))
        model.showPreviousMonth()
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 10))
        XCTAssertTrue(model.canShowNextMonth)
        model.showNextMonth()
        XCTAssertEqual(model.visibleMonth, CalendarMonth(year: 2026, month: 11))
    }

    func testTheMonthFollowsTodayUntilTheUserMoves() {
        let lastDayOfOctober = day(2026, 10, 31)
        let october = content(sampleLog(), today: lastDayOfOctober)
        XCTAssertEqual(october.grid.month, CalendarMonth(year: 2026, month: 10))
        // nil month means "today's month", so the next day shows November.
        XCTAssertEqual(content(sampleLog(), today: lastDayOfOctober + 1).grid.month, CalendarMonth(year: 2026, month: 11))
        // A chosen month stays.
        XCTAssertEqual(content(sampleLog(), today: lastDayOfOctober + 1, month: CalendarMonth(year: 2026, month: 10)).grid.month,
                       CalendarMonth(year: 2026, month: 10))
    }

    func testMonthArithmeticRollsOverYears() {
        XCTAssertEqual(CalendarMonth(year: 2027, month: 0), CalendarMonth(year: 2026, month: 12))
        XCTAssertEqual(CalendarMonth(year: 2026, month: 13), CalendarMonth(year: 2027, month: 1))
        XCTAssertEqual(CalendarMonth(year: 2026, month: 1).adding(months: -25), CalendarMonth(year: 2023, month: 12))
        XCTAssertEqual(CalendarMonth(year: 0, month: 1).previous, CalendarMonth(year: -1, month: 12))
        XCTAssertEqual(CalendarMonth(containing: today), CalendarMonth(year: 2026, month: 11))
        XCTAssertTrue(CalendarMonth(year: 2025, month: 12) < CalendarMonth(year: 2026, month: 1))
        XCTAssertEqual(CalendarMonth(year: 2026, month: 11).firstDay, day(2026, 11, 1))
        XCTAssertEqual(CalendarMonth(year: 2026, month: 11).lastDay, day(2026, 11, 30))
    }

    // MARK: VoiceOver labels

    func testDayLabelsFollowThePattern() {
        var log = sampleLog()
        log.days[today]?.bleed = Bleed(flow: .light)
        let november = content(log).grid.days
        func label(_ dayOfMonth: Int) -> String? {
            november.first { $0.day == day(2026, 11, dayOfMonth) }?.accessibilityLabel
        }
        XCTAssertEqual(label(11), "Today, 11 November, bleed logged, other entries")
        XCTAssertEqual(label(3), "3 November, bleed logged, other entries")
        XCTAssertEqual(label(9), "9 November, other entries")
        XCTAssertEqual(label(12), "12 November")
        XCTAssertEqual(november.first { $0.day == day(2026, 11, 12) }?.listTitle, "Thu 12")

        // Without today's bleed, the sample predicts 26 to 30 November.
        let predicted = content(sampleLog()).grid.days.first { $0.day == day(2026, 11, 28) }
        XCTAssertEqual(predicted?.accessibilityLabel, "28 November, bleed predicted")
    }

    func testLabelsUseTheChosenWordAndTheLocale() {
        let visitor = content(sampleLog(word: "visitor")).grid.days.first { $0.isToday }
        XCTAssertEqual(visitor?.accessibilityLabel, "Today, 11 November, other entries")
        let fourth = content(sampleLog(word: "visitor")).grid.days.first { $0.day == day(2026, 11, 4) }
        XCTAssertEqual(fourth?.accessibilityLabel, "4 November, visitor logged")

        let american = content(sampleLog(), calendar: calendar(firstWeekday: 1, locale: "en_US"))
        XCTAssertEqual(american.grid.days.first { $0.isToday }?.accessibilityLabel, "Today, November 11, other entries")
        XCTAssertEqual(american.grid.title, "November 2026")
        XCTAssertEqual(american.history[1].title, "Oct\u{00A0}4")
        XCTAssertEqual(american.previousMonth.accessibilityLabel, "Previous month, October 2026")
    }
}
