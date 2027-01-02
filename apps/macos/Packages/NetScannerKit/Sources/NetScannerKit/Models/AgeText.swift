import Foundation

extension Date {
    /// "5 minutes ago", to stand on its own. A time ahead, after the clock
    /// was set back, counts as now.
    public func ageText(now: Date = .now, locale: Locale = .current) -> String {
        let minutes = Int(now.timeIntervalSince(self) / 60)
        guard minutes >= 1 else { return String(localized: "Just now", bundle: .module) }
        let age =
            switch minutes {
            case ..<60: DateComponents(minute: -minutes)
            case ..<(24 * 60): DateComponents(hour: -(minutes / 60))
            default: DateComponents(day: -(minutes / (24 * 60)))
            }

        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.formattingContext = .beginningOfSentence
        return formatter.localizedString(from: age)
    }
}
