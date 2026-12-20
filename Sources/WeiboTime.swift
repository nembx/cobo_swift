import Foundation

struct WeiboTime: Codable, Hashable {
    private let raw: String
    let date: Date?

    private static let parsers: [DateFormatter] = [
        "EEE MMM dd HH:mm:ss Z yyyy", "yyyy-MM-dd'T'HH:mm:ssXXXXX", "yyyy-MM-dd'T'HH:mm:ss.SSSXXXXX",
        "yyyy-MM-dd HH:mm:ss", "yyyy-MM-dd HH:mm"
    ].map { pattern in
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = .autoupdatingCurrent
        formatter.dateFormat = pattern
        return formatter
    }

    init(_ value: String) {
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        raw = text
        if text.isEmpty { date = nil }
        else if [10, 13].contains(text.count), let epoch = Int64(text), epoch > 0 {
            date = Date(timeIntervalSince1970: Double(epoch) / (text.count == 13 ? 1000 : 1))
        } else { date = Self.parsers.lazy.compactMap { $0.date(from: text) }.first }
    }

    init(from decoder: Decoder) throws { self.init(try decoder.singleValueContainer().decode(String.self)) }
    func encode(to encoder: Encoder) throws { var container = encoder.singleValueContainer(); try container.encode(raw) }

    private static let gregorianCalendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .autoupdatingCurrent
        return calendar
    }()

    func label(at now: Date = .now, timeZone: TimeZone = .autoupdatingCurrent) -> String {
        guard let date else { return raw }
        let age = now.timeIntervalSince(date)
        if age < 60 { return "刚刚" }
        if age < 3600 { return "\(Int(age / 60))分钟前" }
        if age < 86400 { return "\(Int(age / 3600))小时前" }
        let calendar: Calendar
        if timeZone == .autoupdatingCurrent {
            calendar = Self.gregorianCalendar
        } else {
            var custom = Calendar(identifier: .gregorian)
            custom.timeZone = timeZone
            calendar = custom
        }
        let year = calendar.component(.year, from: date)
        let day = String(format: "%02d-%02d", calendar.component(.month, from: date), calendar.component(.day, from: date))
        return year == calendar.component(.year, from: now) ? day : "\(year)-\(day)"
    }
}
