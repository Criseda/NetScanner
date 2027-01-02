import Foundation

extension Date {
    /// The time, with the day unless that is today: saved results can be
    /// weeks old, and "14:02" alone would pass for today's.
    public func momentText(now: Date = .now, calendar: Calendar = .current) -> String {
        calendar.isDate(self, inSameDayAs: now)
            ? formatted(date: .omitted, time: .standard)
            : formatted(date: .abbreviated, time: .shortened)
    }
}
