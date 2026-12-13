import Foundation

/// Pure five-field scheduler preview. Never registers a timer or executes work.
enum SATCronPreview {
    enum InvalidSchedule: Error { case expression, timezone }
    struct Field {
        let values: Set<Int>
        let unrestricted: Bool
    }
    struct Pattern {
        let minutes: Field, hours: Field, days: Field, months: Field, weekdays: Field
        init(_ expression: String) throws {
            guard expression.utf16.count <= 256 else { throw InvalidSchedule.expression }
            var parts = expression.uppercased().split(whereSeparator: \.isWhitespace).map(String.init)
            guard parts.count == 5 else { throw InvalidSchedule.expression }
            for (index, names) in [(3, ["JAN", "FEB", "MAR", "APR", "MAY", "JUN", "JUL", "AUG", "SEP", "OCT", "NOV", "DEC"]), (4, ["SUN", "MON", "TUE", "WED", "THU", "FRI", "SAT"])] {
                let tokens = try NSRegularExpression(pattern: "[A-Z]+")
                let original = parts[index]
                for match in tokens.matches(in: original, range: NSRange(original.startIndex..., in: original)).reversed() {
                    guard let range = Range(match.range, in: parts[index]), let offset = names.firstIndex(of: String(parts[index][range])) else { continue }
                    parts[index].replaceSubrange(range, with: String(offset + (index == 3 ? 1 : 0)))
                }
            }
            minutes = try SATCronPreview.field(parts[0], range: 0...59, maximumStep: 59)
            hours = try SATCronPreview.field(parts[1], range: 0...23, maximumStep: 23)
            days = try SATCronPreview.field(parts[2], range: 1...31, maximumStep: 31)
            months = try SATCronPreview.field(parts[3], range: 1...12, maximumStep: 12)
            weekdays = try SATCronPreview.field(parts[4], range: 0...7, maximumStep: 7, sunday: true)
        }
        func matchesDay(_ date: Date, calendar: Calendar) -> Bool {
            let day = calendar.component(.day, from: date)
            let weekday = calendar.component(.weekday, from: date) - 1
            let dom = days.values.contains(day), dow = weekdays.values.contains(weekday)
            if days.unrestricted { return dow }
            if weekdays.unrestricted { return dom }
            return dom || dow
        }
    }
    private static func field(_ text: String, range: ClosedRange<Int>, maximumStep: Int, sunday: Bool = false) throws -> Field {
        guard !text.isEmpty, text.allSatisfy({ "0123456789*,/-".contains($0) }) else { throw InvalidSchedule.expression }
        var values = Set<Int>()
        for item in text.split(separator: ",", omittingEmptySubsequences: false) {
            let parts = item.split(separator: "/", omittingEmptySubsequences: false)
            guard (1...2).contains(parts.count) else { throw InvalidSchedule.expression }
            let step: Int
            if parts.count == 2 {
                guard let parsed = Int(parts[1]), (1...maximumStep).contains(parsed) else { throw InvalidSchedule.expression }
                step = parsed
            } else { step = 1 }
            let start: Int, end: Int
            if parts[0] == "*" { start = range.lowerBound; end = range.upperBound }
            else {
                let bounds = parts[0].split(separator: "-", omittingEmptySubsequences: false)
                guard (1...2).contains(bounds.count), let lower = Int(bounds[0]), range.contains(lower) else { throw InvalidSchedule.expression }
                start = lower
                if bounds.count == 2 {
                    guard let upper = Int(bounds[1]), range.contains(upper), upper >= lower else { throw InvalidSchedule.expression }
                    end = upper
                } else {
                    // Croner 10.0.1 defaults to strict ranges: 5/10 is invalid.
                    guard parts.count == 1 else { throw InvalidSchedule.expression }
                    end = lower
                }
            }
            for value in stride(from: start, through: end, by: step) { values.insert(sunday && value == 7 ? 0 : value) }
        }
        return Field(values: values, unrestricted: text == "*")
    }
    static func isValid(_ expression: String) -> Bool { (try? Pattern(expression)) != nil }

    static func nextRun(expression: String, timezone: String, after now: Date) throws -> Date? {
        let pattern = try Pattern(expression)
        guard !timezone.isEmpty, let zone = TimeZone(identifier: timezone) else { throw InvalidSchedule.timezone }
        var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
        var day = calendar.startOfDay(for: now)
        let currentYear = calendar.component(.year, from: day)
        // Five-field Gregorian schedules have no year constraint. Even leap days
        // across a non-leap century recur within eight years; impossible dates exhaust this bound.
        while calendar.component(.year, from: day) <= currentYear + 8 {
            guard let following = calendar.date(byAdding: .day, value: 1, to: day), following > day else { return nil }
            if pattern.months.values.contains(calendar.component(.month, from: day)), pattern.matchesDay(day, calendar: calendar) {
                let transitionDay = zone.secondsFromGMT(for: day) != zone.secondsFromGMT(for: following)
                for hour in pattern.hours.values.sorted() {
                    for minute in pattern.minutes.values.sorted() {
                        var components = calendar.dateComponents([.year, .month, .day], from: day)
                        components.hour = hour; components.minute = minute; components.second = 0
                        let candidate = transitionDay
                            ? calendar.date(bySettingHour: hour, minute: minute, second: 0, of: day, matchingPolicy: .strict, repeatedTimePolicy: .first)
                            : calendar.date(from: components)
                        guard let first = candidate else { continue }
                        // Pinned Croner 10.0.1 uses the first occurrence in a DST overlap.
                        guard first > now, first >= day, first < following else { continue }
                        let actual = calendar.dateComponents([.hour, .minute], from: first)
                        // Reject normalization of nonexistent DST wall-clock times.
                        guard actual.hour == hour, actual.minute == minute else { continue }
                        return first
                    }
                }
            }
            day = following
        }
        return nil
    }

    static func nextRun(intervalID: String, expression: String, timezone: String, enabled: Bool, after now: Date) throws -> Date? {
        guard enabled, intervalID != SATAutomationCatalog.manualIntervalID else { return nil }
        let expressions = [expression] + (SATAutomationCatalog.pulseIntervals.first { $0.id == intervalID }?.weekendExpr.map { [$0] } ?? [])
        return try expressions.compactMap { try nextRun(expression: $0, timezone: timezone, after: now) }.min()
    }
    static func hint(intervalID: String, expression: String, timezone: String, enabled: Bool, now: Date) -> String {
        if !enabled { return "Next run: paused" }
        if intervalID == SATAutomationCatalog.manualIntervalID { return "Runs only when you Ping." }
        if timezone.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "Next run: loading timezone…" }
        do {
            guard let next = try nextRun(intervalID: intervalID, expression: expression, timezone: timezone, enabled: enabled, after: now),
                  let zone = TimeZone(identifier: timezone) else { return "Next run: no matching date" }
            var calendar = Calendar(identifier: .gregorian); calendar.timeZone = zone
            let time = DateFormatter(); time.locale = Locale(identifier: "en_US_POSIX"); time.timeZone = zone; time.calendar = calendar; time.dateFormat = "h:mma"
            var prefix = ""
            if !calendar.isDate(now, inSameDayAs: next) {
                let date = DateFormatter(); date.locale = Locale(identifier: "en_US_POSIX"); date.timeZone = zone; date.calendar = calendar; date.dateFormat = "MMM d"
                prefix = date.string(from: next) + ", "
            }
            return "Next run: " + prefix + time.string(from: next).lowercased()
        } catch { return "Next run: unavailable. Check the schedule and timezone." }
    }
}
