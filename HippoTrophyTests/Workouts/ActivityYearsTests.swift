import CoreGraphics
import Foundation
import Testing
@testable import HippoTrophy

/// The full-screen activity graph's years, on a fixed calendar and a fixed
/// "now": Monday, 14 September 2026, weeks starting on Monday.
@MainActor
struct ActivityYearsTests {
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        calendar.firstWeekday = 2
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int, hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    private func years(
        _ activity: [(date: Date, count: Int)] = [],
        since earliest: Date? = nil,
        calendar: Calendar? = nil
    ) -> ActivityYears {
        ActivityYears(
            activity: activity,
            since: earliest,
            now: day(2026, 9, 14, hour: 12),
            calendar: calendar ?? self.calendar,
            locale: Locale(identifier: "en_US")
        )
    }

    // MARK: - Which years, which days

    @Test func everyYearSinceTheFirstWorkoutNewestFirst() {
        // Nothing was logged in 2025; the year is there all the same.
        let data = years([(date: day(2024, 5, 2), count: 3)], since: day(2024, 5, 2))
        #expect(data.years.map(\.year) == [2026, 2025, 2024])
        #expect(data.years.map(\.summary) == ["nothing logged", "nothing logged", "3 sets on 1 day"])
    }

    @Test func withoutAWorkoutThereIsThisYear() {
        #expect(years().years.map(\.year) == [2026])
        // A workout dated ahead does not open a year that has not begun.
        #expect(years(since: day(2028, 1, 1)).years.map(\.year) == [2026])
    }

    @Test func aYearHoldsItsOwnDaysAndNoOthers() throws {
        let data = years(since: day(2024, 1, 1))
        #expect(data.years.map(\.days.count) == [365, 365, 366])
        let year = try #require(data.years.first)
        #expect(year.days.first?.date == day(2026, 1, 1))
        #expect(year.days.last?.date == day(2026, 12, 31))
        #expect(year.weeks.allSatisfy { $0.days.count == 7 })
        // 1 January 2026 is a Thursday: three places before it stay empty.
        #expect(year.weeks[0].days.map { $0 == nil } == [true, true, true, false, false, false, false])
    }

    @Test func aLeapYearStartingOnTheLastWeekdayTakesFiftyFourColumns() {
        // 1 January 2012 was a Sunday.
        let data = years(since: day(2012, 1, 1))
        #expect(data.years.last?.weeks.count == 54)
        #expect(data.columnCount == 54)
        #expect(years().columnCount == 53)
    }

    @Test func theWeekStartsWhereTheCalendarSays() throws {
        var sunday = calendar
        sunday.firstWeekday = 1
        let year = try #require(years(calendar: sunday).years.first)
        #expect(year.weeks[0].days.map { $0 == nil } == [true, true, true, true, false, false, false])
        #expect(year.weeks[1].days[0]?.date == day(2026, 1, 4))
    }

    @Test func eachMonthIsNamedOverTheWeekOfItsFirst() throws {
        let year = try #require(years().years.first)
        let labelled = year.weeks.filter { $0.monthLabel != nil }
        #expect(labelled.map(\.monthLabel) == ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
        // 1 October 2026 is a Thursday.
        #expect(labelled[9].start == day(2026, 9, 28))
    }

    @Test func todayIsInTheCurrentYearOnlyAndTheRestIsAhead() throws {
        let data = years(since: day(2025, 1, 1))
        #expect(data.years[1].currentWeekIndex == nil)
        let index = try #require(data.years[0].currentWeekIndex)
        #expect(data.years[0].weeks[index].start == day(2026, 9, 14))
        #expect(data.day(on: day(2026, 9, 14))?.isFuture == false)
        #expect(data.day(on: day(2026, 9, 15))?.isFuture == true)
    }

    // MARK: - Counting

    @Test func allYearsAreShadedOnOneScale() throws {
        let data = years(
            [(date: day(2025, 3, 3), count: 20), (date: day(2026, 3, 3), count: 10)],
            since: day(2025, 3, 3)
        )
        #expect(data.maxCount == 20)
        let before = try #require(data.day(on: day(2025, 3, 3)))
        let now = try #require(data.day(on: day(2026, 3, 3)))
        #expect(data.level(of: before) == 4)
        #expect(data.level(of: now) == 3)
    }

    @Test func aYearIsSummedUpInSetsAndDays() {
        let data = years([
            (date: day(2026, 3, 3, hour: 8), count: 10), (date: day(2026, 3, 3, hour: 18), count: 2),
            (date: day(2026, 3, 5), count: 1),
            // Strength training from Apple Health, its sets unknown.
            (date: day(2026, 3, 7), count: 0),
            (date: day(2025, 3, 7), count: 0),
        ], since: day(2025, 3, 7))
        #expect(data.years.map(\.summary) == ["13 sets on 3 days", "1 day"])
    }

    @Test func newYearsEveAndNewYearsDayAreInTheirOwnYears() {
        let data = years([
            (date: day(2025, 12, 31, hour: 23), count: 4),
            (date: day(2026, 1, 1, hour: 1), count: 5),
        ], since: day(2025, 12, 31))
        #expect(data.years.map(\.summary) == ["5 sets on 1 day", "4 sets on 1 day"])
    }

    // MARK: - Where the cells go

    @Test func lyingDownAYearFitsTheScreen() {
        let layout = ActivityYearsLayout(size: CGSize(width: 750, height: 381), gridWidth: 715, columns: 53)
        #expect(!layout.scrollsSideways)
        #expect(abs(layout.width(columns: 53) - 715) < 0.001)
    }

    @Test func uprightTheCellsAreLargerAndTheYearScrolls() {
        let layout = ActivityYearsLayout(size: CGSize(width: 402, height: 778), gridWidth: 340, columns: 53)
        #expect(layout.scrollsSideways)
        #expect(layout.cellSize > 15)
        #expect(layout.width(columns: 53) > 340)
    }

    @Test func aTapMeansTheCellOrTheGapBehindIt() throws {
        let year = try #require(years().years.first)
        let layout = ActivityYearsLayout(size: CGSize(width: 402, height: 778), gridWidth: 340, columns: 53)
        let cell = layout.cell(week: 1, weekday: 2)
        #expect(layout.day(at: CGPoint(x: cell.midX, y: cell.midY), in: year)?.date == day(2026, 1, 7))
        #expect(layout.day(at: CGPoint(x: cell.maxX + 1, y: cell.maxY + 1), in: year)?.date == day(2026, 1, 7))
        // A place outside the year, and nowhere at all.
        #expect(layout.day(at: CGPoint(x: 1, y: 1), in: year) == nil)
        #expect(layout.day(at: CGPoint(x: -1, y: 5), in: year) == nil)
        #expect(layout.day(at: CGPoint(x: 5000, y: 5), in: year) == nil)
        #expect(layout.day(at: CGPoint(x: 25, y: 500), in: year) == nil)
    }

    @Test func itOpensOnTheCurrentWeekWithoutScrollingPastAnEnd() {
        func offset(_ week: Int, content: CGFloat = 1060) -> CGFloat {
            ActivityYearsLayout.offset(showing: week, columns: 53, content: content, viewport: 340)
        }
        #expect(offset(2) == 0)
        #expect(offset(30) == 32 * 20 - 340)
        #expect(offset(52) == 1060 - 340)
        // Lying down, the year fits and stays put.
        #expect(offset(49, content: 340) == 0)
    }
}
