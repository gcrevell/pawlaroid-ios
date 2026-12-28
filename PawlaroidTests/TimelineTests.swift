import Foundation
import Testing
@testable import Pawlaroid

struct TimelineTests {
    private let calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        calendar.timeZone = TimeZone(identifier: "America/New_York")!
        return calendar
    }()

    private func photo(_ year: Int, _ month: Int, _ day: Int, _ status: Timeline.Photo.Status = .waiting) -> Timeline.Photo {
        Timeline.Photo(date: calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)), status: status)
    }

    private func timeline(_ photos: [Timeline.Photo]) -> Timeline {
        Timeline(photos, calendar: calendar)
    }

    @Test("Going to a photo's place and back gives the same photo, across 60,000 of them")
    func roundTrip() {
        let newest = photo(2026, 12, 22).date!
        let timeline = timeline((0..<60_000).map { index in
            Timeline.Photo(date: newest - Double(index / 3) * 24_000 - Double(index % 3), status: .waiting)
        })
        #expect((0..<60_000).allSatisfy { timeline.photo(at: timeline.place(of: $0)) == $0 })
    }

    @Test("The newest photo is at the top, the oldest at the bottom, and a place past either end stays there")
    func ends() {
        let timeline = timeline([photo(2026, 12, 22), photo(2020, 5, 1), photo(2012, 1, 1)])
        #expect(timeline.place(of: 0) == 0)
        #expect(timeline.place(of: 2) == 1)
        #expect(timeline.photo(at: -0.5) == 0)
        #expect(timeline.photo(at: 1.5) == 2)
    }

    @Test("A place goes by date, however many photos are around it")
    func placeByDate() {
        let timeline = timeline([photo(2026, 1, 11)] + Array(repeating: photo(2026, 1, 6), count: 300) + [photo(2026, 1, 1)])
        #expect(timeline.place(of: 1) == 0.5)
        #expect(timeline.photo(at: 0.2) == 0)
        #expect(timeline.photo(at: 0.3) == 1)
        #expect(timeline.photo(at: 0.8) == 301)
    }

    @Test("The bottom is the last photo, even when the oldest ones share a date or have none", arguments: [true, false])
    func bottom(isDated: Bool) {
        let scan = isDated ? photo(1990, 1, 1) : Timeline.Photo(date: nil, status: .waiting)
        let timeline = timeline([photo(2026, 12, 22), photo(2015, 6, 1)] + Array(repeating: scan, count: 3000))
        #expect(timeline.place(of: 3001) == 1)
        #expect(timeline.photo(at: 1) == 3001)
    }

    @Test("Without two different dates, places go by index", arguments: [true, false])
    func noSpan(isDated: Bool) {
        let photo = isDated ? photo(2026, 7, 4) : Timeline.Photo(date: nil, status: .waiting)
        let timeline = timeline(Array(repeating: photo, count: 3001))
        #expect(timeline.place(of: 1500) == 0.5)
        #expect((0...3000).allSatisfy { timeline.photo(at: timeline.place(of: $0)) == $0 })
    }

    @Test("From photos that share a date, dragging down never goes to a newer photo, nor dragging up to an older one")
    func dragFromSharedDate() {
        let timeline = timeline([photo(2026, 1, 1)] + Array(repeating: photo(2015, 1, 1), count: 5000) + [photo(2005, 1, 1)])
        let place = timeline.place(of: 3000)
        #expect((1...5000).contains(timeline.photo(at: place)!))
        #expect(timeline.photo(at: place + 0.001) == 5000)
        #expect(timeline.photo(at: place - 0.001) == 1)
    }

    @Test("A bar for each month with photos, by the count to the power of 0.7, with its uploaded part")
    func months() {
        let timeline = timeline(
            Array(repeating: photo(2026, 3, 31, .uploaded), count: 100)
                + [photo(2026, 1, 20, .uploaded)] + Array(repeating: photo(2026, 1, 10), count: 3)
                + [photo(2025, 12, 1)]
        )
        #expect(timeline.months.count == 3)
        #expect(timeline.months.map(\.uploaded) == [1, 0.25, 0])
        #expect(timeline.months.map(\.length) == [1, pow(0.04, 0.7), pow(0.01, 0.7)])
        let january = timeline.months[1].place
        #expect(timeline.place(of: 100) < january && january < timeline.place(of: 101))
        #expect(timeline.months.allSatisfy { (0...1).contains($0.place) })
    }

    @Test("Skipped photos change no bar, and can still be scrolled to")
    func skipped() {
        let march = photo(2026, 3, 31, .uploaded), january = photo(2026, 1, 1)
        let skipped = [photo(2026, 3, 1, .skipped), photo(2026, 2, 10, .skipped)]
        let timeline = timeline([march] + skipped + [january])
        #expect(timeline.months == self.timeline([march, january]).months)
        #expect(timeline.photo(at: timeline.place(of: 2)) == 2)
        #expect(self.timeline(skipped).months.isEmpty)
    }

    @Test("A single photo, and a library from one day, work")
    func short() {
        let single = timeline([photo(2026, 7, 4, .uploaded)])
        #expect(single.place(of: 0) == 0)
        #expect(single.photo(at: 1) == 0)
        #expect(single.months == [Timeline.Month(place: 0, length: 1, uploaded: 1)])
        #expect(single.years(spacing: 0.05) == [Timeline.Year(name: "2026", place: 0)])

        let noon = photo(2026, 7, 4).date!
        let day = timeline([noon + 3600, noon, noon - 3600].map { Timeline.Photo(date: $0, status: .waiting) })
        #expect((0..<3).map(day.place) == [0, 0.5, 1])
        #expect(day.months == [Timeline.Month(place: 0.5, length: 1, uploaded: 0)])
        #expect(day.years(spacing: 0.05) == [Timeline.Year(name: "2026", place: 1)])
    }

    @Test("Photos with no date are at the bottom, with no bar")
    func undated() {
        let undated = Timeline.Photo(date: nil, status: .waiting)
        let timeline = timeline([photo(2026, 3, 1), photo(2026, 1, 1), undated])
        #expect(timeline.place(of: 2) == 1)
        #expect(timeline.months.count == 2)
        #expect(self.timeline([undated]).photo(at: 1) == 0)
        #expect(self.timeline([]).photo(at: 0) == nil)
    }

    @Test("Each year's label is where the year starts, and the oldest year's is at the bottom")
    func years() {
        let timeline = timeline([photo(2026, 12, 22), photo(2026, 1, 1), photo(2025, 1, 1), photo(2024, 3, 1)])
        let years = timeline.years(spacing: 0.05)
        #expect(years.map(\.name) == ["2026", "2025", "2024"])
        #expect(abs(years[1].place - timeline.place(of: 2)) < 0.001)
        #expect(years[2].place == 1)
    }

    @Test("Labels that would overlap are left out evenly", arguments: [(15, 1), (30, 2), (60, 3)])
    func manyYears(count: Int, step: Int) {
        let spacing = 0.04
        let years = timeline([photo(2026, 12, 22), photo(2027 - count, 11, 1)]).years(spacing: spacing)
        #expect(zip(years, years.dropFirst()).allSatisfy { $1.place - $0.place >= spacing })
        #expect(years.map(\.name) == stride(from: 2026, to: 2027 - count, by: -step).map(String.init))
    }

    @Test("A calendar with shorter years keeps its labels", arguments: [Calendar.Identifier.islamicUmmAlQura, .hebrew])
    func shorterYears(identifier: Calendar.Identifier) {
        var shorter = Calendar(identifier: identifier)
        shorter.timeZone = calendar.timeZone
        let years = Timeline([photo(2026, 12, 22), photo(2002, 3, 20)], calendar: shorter).years(spacing: 0.04)
        #expect(years.count > 10)
        #expect(zip(years, years.dropFirst()).allSatisfy { $1.place - $0.place >= 0.04 })
    }
}
