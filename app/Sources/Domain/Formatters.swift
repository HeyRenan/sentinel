import Foundation

final class LockedDateFormatter: @unchecked Sendable {
    private let lock = NSLock()
    private let formatter: DateFormatter

    init(format: String, localeIdentifier: String? = nil) {
        let fmt = DateFormatter()
        if let localeIdentifier {
            fmt.locale = Locale(identifier: localeIdentifier)
        }
        fmt.dateFormat = format
        self.formatter = fmt
    }

    func string(from date: Date) -> String {
        lock.lock()
        defer { lock.unlock() }
        return formatter.string(from: date)
    }

    func date(from string: String) -> Date? {
        lock.lock()
        defer { lock.unlock() }
        return formatter.date(from: string)
    }
}

enum Formatters {
    static let isoDay = LockedDateFormatter(format: "yyyy-MM-dd", localeIdentifier: "en_US_POSIX")
    static let shortDayBR = LockedDateFormatter(format: "dd/MM", localeIdentifier: "pt_BR")
    static let shortDayUS = LockedDateFormatter(format: "MM/dd", localeIdentifier: "en_US_POSIX")
    static let timestamp = LockedDateFormatter(format: "yyyy-MM-dd HH:mm:ss", localeIdentifier: "en_US_POSIX")
    static let compactStamp = LockedDateFormatter(format: "yyyyMMdd-HHmmss", localeIdentifier: "en_US_POSIX")
}

struct WorkSchedule: Equatable, Sendable {
    var enabled: Bool
    var workStart: Int // minutes since midnight (0...1439)
    var workEnd: Int   // minutes since midnight (0...1439)
    var workDays: Set<Int> // Calendar weekday: 1=Sun ... 7=Sat

    static let defaultWeekdays: Set<Int> = [2, 3, 4, 5, 6]
    static let `default` = WorkSchedule(
        enabled: true,
        workStart: 8 * 60,
        workEnd: 18 * 60,
        workDays: defaultWeekdays
    )

    func isOutsideSchedule(at date: Date = Date(), calendar: Calendar = .current) -> Bool {
        guard enabled else { return false }
        let comps = calendar.dateComponents([.weekday, .hour, .minute], from: date)
        if !workDays.isEmpty, let weekday = comps.weekday, !workDays.contains(weekday) {
            return true
        }
        let minute = (comps.hour ?? 0) * 60 + (comps.minute ?? 0)
        if workStart <= workEnd {
            return minute < workStart || minute > workEnd
        }
        // Overnight shift (e.g. 22:00 -> 06:00)
        return minute > workEnd && minute < workStart
    }

    func isGuardArmed(
        awayMode: Bool,
        hasPassword: Bool,
        isOwnerUnlocked: Bool,
        at date: Date = Date(),
        calendar: Calendar = .current
    ) -> Bool {
        if awayMode { return true }
        if hasPassword && isOwnerUnlocked { return false }
        return isOutsideSchedule(at: date, calendar: calendar)
    }
}

func formatHoursMinutes(_ minutes: Int) -> String {
    let clamped = max(0, min(1439, minutes))
    return String(format: "%02d:%02d", clamped / 60, clamped % 60)
}

func formatShortDay(_ isoDay: String) -> String {
    guard let date = Formatters.isoDay.date(from: isoDay) else {
        return String(isoDay.suffix(5))
    }
    return L10n.isPortuguese
        ? Formatters.shortDayBR.string(from: date)
        : Formatters.shortDayUS.string(from: date)
}

func formatTimePart(_ ts: String) -> String {
    if let spaceIdx = ts.firstIndex(of: " ") {
        return String(ts[ts.index(after: spaceIdx)...])
    }
    return ts
}

func formatRelativeTime(_ ts: String) -> String {
    let normalized = ts.count == 16 ? ts + ":00" : ts
    guard let date = Formatters.timestamp.date(from: normalized) else {
        return formatTimePart(ts)
    }
    let elapsed = max(0, Int(Date().timeIntervalSince(date)))
    if elapsed < 60 { return tr("now", pt: "agora") }
    if elapsed < 3600 { return tr("\(elapsed / 60)m ago", pt: "há \(elapsed / 60) min") }
    if elapsed < 86400 { return tr("\(elapsed / 3600)h ago", pt: "há \(elapsed / 3600) h") }
    return tr("\(elapsed / 86400)d ago", pt: "há \(elapsed / 86400) d")
}

func parseCommaList(_ raw: String) -> [String] {
    let items = raw
        .split(whereSeparator: { $0 == "," || $0 == ";" })
        .map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }
        .filter { !$0.isEmpty }
    return Array(Set(items)).sorted()
}
