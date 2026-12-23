import Foundation

// Places run from 0 at the newest photo to 1 at the oldest.
struct Timeline: Sendable {
    struct Photo: Sendable {
        enum Status { case uploaded, waiting, skipped }

        let date: Date?
        let status: Status
    }

    struct Month: Equatable, Sendable {
        let place: Double
        let length: Double
        let uploaded: Double
    }

    struct Year: Equatable, Sendable {
        let name: String
        let place: Double
    }

    let months: [Month]
    private let dates: [Date]
    private let photoCount: Int
    private let calendar: Calendar

    // The photos are newest first, followed by the ones with no date.
    init(_ photos: [Photo], calendar: Calendar) {
        dates = photos.prefix { $0.date != nil }.compactMap(\.date)
        photoCount = photos.count
        self.calendar = calendar

        var counts: [(place: Double, uploaded: Int, total: Int)] = []
        var first = 0
        while first < dates.count {
            let month = calendar.dateInterval(of: .month, for: dates[first])!
            let end = dates[first...].firstIndex { $0 < month.start } ?? dates.count
            let backedUp = photos[first..<end].filter { $0.status != .skipped }
            if !backedUp.isEmpty {
                let middle = (Self.place(of: month.start, in: dates) + Self.place(of: month.end, in: dates)) / 2
                counts.append((middle, backedUp.count { $0.status == .uploaded }, backedUp.count))
            }
            first = end
        }
        let most = Double(counts.map(\.total).max() ?? 0)
        months = counts.map { place, uploaded, total in
            Month(place: place, length: pow(Double(total) / most, 0.7), uploaded: Double(uploaded) / Double(total))
        }
    }

    func place(of photo: Int) -> Double {
        guard hasSpan else { return photoCount > 1 ? Double(photo) / Double(photoCount - 1) : 0 }
        return photo < dates.count ? Self.place(of: dates[photo], in: dates) : 1
    }

    func photo(at place: Double) -> Int? {
        guard photoCount > 0 else { return nil }
        let place = min(max(place, 0), 1)
        guard hasSpan, place < 1 else { return Int((place * Double(photoCount - 1)).rounded()) }
        let date = dates[0] - place * dates[0].timeIntervalSince(dates.last!)
        let older = min(firstPhoto(from: date), dates.count - 1), newer = max(older - 1, 0)
        let isNewerCloser = dates[newer].timeIntervalSince(date) < date.timeIntervalSince(dates[older])
        return isNewerCloser ? newer : older
    }

    // The spacing is the least distance between two labels, as a share of the track.
    func years(spacing: Double) -> [Year] {
        guard let newest = dates.first, let oldest = dates.last else { return [] }
        let shortestYear = 353.0 * 24 * 60 * 60
        let step = max(1, Int((min(spacing, 1) * newest.timeIntervalSince(oldest) / shortestYear).rounded(.up)))
        let style = Date.FormatStyle(locale: calendar.locale ?? .current, calendar: calendar, timeZone: calendar.timeZone)
        var years: [Year] = []
        var start = calendar.dateInterval(of: .year, for: newest)!.start
        while calendar.date(byAdding: .year, value: 1, to: start)! > oldest {
            let place = Self.place(of: start, in: dates)
            if let last = years.last, place - last.place < spacing { break }
            years.append(Year(name: start.formatted(style.year()), place: place))
            start = calendar.date(byAdding: .year, value: -step, to: start)!
        }
        return years
    }

    private var hasSpan: Bool { dates.first != dates.last }

    private func firstPhoto(from date: Date) -> Int {
        var low = 0, high = dates.count
        while low < high {
            let middle = (low + high) / 2
            if dates[middle] > date { low = middle + 1 } else { high = middle }
        }
        return low
    }

    private static func place(of date: Date, in dates: [Date]) -> Double {
        guard let newest = dates.first, let oldest = dates.last, newest > oldest else { return 0 }
        return min(max(newest.timeIntervalSince(date) / newest.timeIntervalSince(oldest), 0), 1)
    }
}
