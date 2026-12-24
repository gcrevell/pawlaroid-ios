import Foundation

struct PhotoSection: Equatable, Sendable {
    let name: String
    let photos: Range<Int>

    var photoCount: String { "\(photos.count.formatted()) \(photos.count == 1 ? "photo" : "photos")" }
}

enum PhotoSections: Sendable {
    // The dates are newest first, followed by the photos with none.
    static func group(_ dates: [Date?], today: Date, calendar: Calendar) -> [PhotoSection] {
        func daysAgo(_ days: Int) -> Date {
            calendar.startOfDay(for: calendar.date(byAdding: .day, value: -days, to: calendar.startOfDay(for: today))!)
        }
        let startOfToday = daysAgo(0), yesterday = daysAgo(1), lastWeek = daysAgo(6)
        let thisMonth = calendar.dateInterval(of: .month, for: today)!.start
        let thisYear = calendar.dateInterval(of: .year, for: today)!.start
        let style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)

        func section(of date: Date?) -> (name: String, oldest: Date?) {
            guard let date else { return ("No date", nil) }
            if date >= startOfToday { return ("Today", startOfToday) }
            if date >= yesterday { return ("Yesterday", yesterday) }
            if date >= lastWeek { return (date.formatted(style.month(.wide).day()), calendar.startOfDay(for: date)) }
            if date >= thisMonth { return ("Earlier this month", thisMonth) }
            let month = calendar.dateInterval(of: .month, for: date)!.start
            if date >= thisYear { return (date.formatted(style.month(.wide)), month) }
            return (date.formatted(style.month(.abbreviated).year()), month)
        }

        var sections: [PhotoSection] = []
        var first = 0
        while first < dates.count {
            let (name, oldest) = section(of: dates[first])
            let end = dates[first...].firstIndex { date in
                guard let date, let oldest else { return date != nil || oldest != nil }
                return date < oldest
            } ?? dates.count
            sections.append(PhotoSection(name: name, photos: first..<end))
            first = end
        }
        return sections
    }
}
