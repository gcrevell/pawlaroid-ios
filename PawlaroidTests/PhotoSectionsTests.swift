import Foundation
import Testing
@testable import Pawlaroid

struct PhotoSectionsTests {
    private func calendar(_ timeZone: String = "Asia/Tokyo") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: timeZone)!
        return calendar
    }

    private func date(_ text: String, in calendar: Calendar) throws -> Date {
        try Date.ISO8601FormatStyle(dateTimeSeparator: .space, timeZone: calendar.timeZone)
            .year().month().day().time(includingFractionalSeconds: false).parse(text)
    }

    private func expect(_ photos: [(String?, String)], today: String, in timeZone: String = "Asia/Tokyo",
                        sourceLocation: SourceLocation = #_sourceLocation) throws {
        let calendar = calendar(timeZone)
        let dates = try photos.map { taken, _ in try taken.map { try date($0, in: calendar) } }
        let sections = PhotoSections.group(dates, today: try date(today, in: calendar), calendar: calendar)
        #expect(sections.flatMap { Array($0.photos) } == Array(photos.indices), sourceLocation: sourceLocation)
        #expect(sections.flatMap { section in section.photos.map { _ in section.name } } == photos.map(\.1),
                sourceLocation: sourceLocation)
        #expect(Set(sections.map(\.name)).count == sections.count, sourceLocation: sourceLocation)
    }

    @Test("In late December, the month has its own header and earlier months go by name")
    func lateDecember() throws {
        try expect([
            ("2026-12-22 12:00:00", "Today"),
            ("2026-12-21 12:00:00", "Yesterday"),
            ("2026-12-20 23:59:59", "December 20"),
            ("2026-12-20 00:00:00", "December 20"),
            ("2026-12-16 00:00:00", "December 16"),
            ("2026-12-15 23:59:59", "Earlier this month"),
            ("2026-12-01 00:00:00", "Earlier this month"),
            ("2026-11-30 23:59:59", "November"),
            ("2026-01-01 00:00:00", "January"),
            ("2025-12-31 23:59:59", "Dec 2025"),
            ("2025-11-30 23:59:59", "Nov 2025"),
        ], today: "2026-12-22 09:00:00")
    }

    @Test("A last week that reaches into the month before leaves the rest of that month under its name")
    func earlyJuly() throws {
        try expect([
            ("2027-07-03 08:00:00", "Today"),
            ("2027-07-02 08:00:00", "Yesterday"),
            ("2027-07-01 00:00:00", "July 1"),
            ("2027-06-30 23:59:59", "June 30"),
            ("2027-06-27 00:00:00", "June 27"),
            ("2027-06-26 23:59:59", "June"),
            ("2027-06-01 00:00:00", "June"),
            ("2027-05-31 23:59:59", "May"),
            ("2027-01-01 00:00:00", "January"),
            ("2026-12-31 23:59:59", "Dec 2026"),
            ("2026-11-30 23:59:59", "Nov 2026"),
        ], today: "2027-07-03 09:00:00")
    }

    @Test("A last week that reaches into the year before leaves the rest of December under its month and year")
    func earlyJanuary() throws {
        try expect([
            ("2027-01-03 08:00:00", "Today"),
            ("2027-01-02 08:00:00", "Yesterday"),
            ("2027-01-01 00:00:00", "January 1"),
            ("2026-12-31 23:59:59", "December 31"),
            ("2026-12-28 00:00:00", "December 28"),
            ("2026-12-27 23:59:59", "Dec 2026"),
            ("2026-12-01 00:00:00", "Dec 2026"),
            ("2026-11-30 23:59:59", "Nov 2026"),
        ], today: "2027-01-03 09:00:00")
    }

    @Test("A day or month with no photos gets no section")
    func gaps() throws {
        let calendar = calendar()
        let dates = [try date("2026-12-20 12:00:00", in: calendar), try date("2026-09-05 12:00:00", in: calendar)]
        let sections = PhotoSections.group(dates, today: try date("2026-12-22 12:00:00", in: calendar), calendar: calendar)
        #expect(sections == [PhotoSection(name: "December 20", photos: 0..<1), PhotoSection(name: "September", photos: 1..<2)])
    }

    @Test("Photos just after and just before midnight go under different days")
    func midnight() throws {
        try expect([
            ("2026-12-22 00:00:00", "Today"),
            ("2026-12-21 23:59:59", "Yesterday"),
        ], today: "2026-12-22 00:00:01")
    }

    @Test("A photo dated after today goes under Today")
    func future() throws {
        try expect([
            ("2031-05-01 12:00:00", "Today"),
            ("2026-12-23 00:00:00", "Today"),
            ("2026-12-22 08:00:00", "Today"),
            ("2026-12-21 08:00:00", "Yesterday"),
        ], today: "2026-12-22 09:00:00")
    }

    @Test("A day that starts at 1:00 for daylight saving time leaves the days before it whole")
    func daylightSaving() throws {
        try expect([
            ("2026-03-08 01:00:00", "Yesterday"),
            ("2026-03-07 23:30:00", "March 7"),
            ("2026-03-03 00:00:00", "March 3"),
            ("2026-03-02 23:30:00", "Earlier this month"),
        ], today: "2026-03-09 12:00:00", in: "America/Havana")
        try expect([
            ("2026-03-07 00:30:00", "Yesterday"),
            ("2026-03-02 00:30:00", "March 2"),
        ], today: "2026-03-08 12:00:00", in: "America/Havana")
    }

    @Test("The same photos move to other sections when the time zone changes")
    func timeZoneChange() throws {
        let utc = calendar("UTC")
        let dates = [try date("2026-12-22 14:30:00", in: utc), try date("2026-11-30 20:00:00", in: utc)]
        let today = try date("2026-12-22 16:00:00", in: utc)
        let names = { PhotoSections.group(dates, today: today, calendar: calendar($0)).map(\.name) }
        #expect(names("America/New_York") == ["Today", "November"])
        #expect(names("Asia/Tokyo") == ["Yesterday", "Earlier this month"])
    }

    @Test("Photos with no date go in one last section")
    func noDate() throws {
        try expect([("2026-12-22 08:00:00", "Today"), (nil, "No date"), (nil, "No date")], today: "2026-12-22 09:00:00")
        try expect([(nil, "No date")], today: "2026-12-22 09:00:00")
    }

    @Test("An empty library has no sections")
    func emptyLibrary() {
        #expect(PhotoSections.group([], today: .now, calendar: calendar()).isEmpty)
    }

    @Test("A section says how many photos it has", arguments: [(1, "1 photo"), (412, "412 photos"), (1234, "\(1234.formatted()) photos")])
    func photoCount(count: Int, text: String) {
        #expect(PhotoSection(name: "Today", photos: 5..<5 + count).photoCount == text)
    }
}
