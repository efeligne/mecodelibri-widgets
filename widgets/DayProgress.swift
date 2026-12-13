import Foundation

enum DayProgress {
    static func read(at now: Date = .now, calendar: Calendar = .autoupdatingCurrent) -> Double? {
        guard let day = calendar.dateInterval(of: .day, for: now), day.duration > 0 else {
            return nil
        }

        return now.timeIntervalSince(day.start) / day.duration * 100
    }
}
