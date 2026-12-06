import Foundation

/// Source dates and minutes are Gregorian civil values with no time zone.
struct MacroFactorDay {
    let iso: String
    let usesSlashes: Bool

    init?(_ text: String) {
        usesSlashes = text.contains("/")
        let parts = text.split(separator: usesSlashes ? "/" : "-", omittingEmptySubsequences: false)
        guard parts.count == 3 else { return nil }
        let y = parts[usesSlashes ? 2 : 0]
        let m = parts[usesSlashes ? 0 : 1]
        let d = parts[usesSlashes ? 1 : 2]
        let widths = usesSlashes ? 1...2 : 2...2
        guard y.utf8.count == 4, widths.contains(m.utf8.count), widths.contains(d.utf8.count),
              let year = digits(y), year > 0, let month = digits(m), (1...12).contains(month),
              let day = digits(d), day > 0 else { return nil }
        let lastDay: Int
        switch month {
        case 2: lastDay = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400)) ? 29 : 28
        case 4, 6, 9, 11: lastDay = 30
        default: lastDay = 31
        }
        guard day <= lastDay else { return nil }
        iso = usesSlashes ? "\(y)-\(month < 10 ? "0" : "")\(month)-\(day < 10 ? "0" : "")\(day)" : text
    }
}

func macroFactorMinute(_ input: String) -> Int? {
    let text = input.replacingOccurrences(of: "\u{202F}", with: " ").replacingOccurrences(of: "\u{00A0}", with: " ")
    let am = text.hasSuffix(" AM")
    let pm = text.hasSuffix(" PM")
    let clock = (am || pm) ? text.dropLast(3) : text[...]
    let parts = clock.split(separator: ":", omittingEmptySubsequences: false)
    guard parts.count == 2, parts[1].utf8.count == 2,
          let hour = digits(parts[0]), let minute = digits(parts[1]), minute < 60 else { return nil }
    if am || pm {
        guard (1...2).contains(parts[0].utf8.count), (1...12).contains(hour) else { return nil }
        return ((hour % 12) + (pm ? 12 : 0)) * 60 + minute
    }
    guard parts[0].utf8.count == 2, hour < 24 else { return nil }
    return hour * 60 + minute
}

private func digits(_ text: Substring) -> Int? {
    guard text.utf8.allSatisfy({ (48...57).contains($0) }) else { return nil }
    return Int(text)
}
