import Foundation

/// Strict, presentation-only conversion of canonical RFC 3339 timestamps.
/// Foundation's ISO 8601 parser may normalize impossible dates or accept
/// trailing text. This mail display supports civil and normalized UTC years
/// 1900–9999, omitting historical cutover dates, unknown local offsets and
/// leap seconds rather than guessing a representation.
public enum MailSummaryTimestamp {
    public static func parse(_ raw: String) -> Date? {
        let bytes = Array(raw.utf8.prefix(36))
        guard (20...35).contains(bytes.count),
              bytes[4] == 45, bytes[7] == 45, bytes[10] == 84,
              bytes[13] == 58, bytes[16] == 58 else { return nil }

        func number(_ start: Int, _ count: Int) -> Int? {
            guard start + count <= bytes.count else { return nil }
            var value = 0
            for byte in bytes[start..<(start + count)] {
                guard (48...57).contains(byte) else { return nil }
                value = value * 10 + Int(byte - 48)
            }
            return value
        }

        guard let year = number(0, 4), (1900...9999).contains(year),
              let month = number(5, 2), (1...12).contains(month),
              let day = number(8, 2), day > 0,
              let hour = number(11, 2), hour <= 23,
              let minute = number(14, 2), minute <= 59,
              let second = number(17, 2), second <= 59 else { return nil }
        let leap = year.isMultiple(of: 4) && (!year.isMultiple(of: 100) || year.isMultiple(of: 400))
        let monthDays = [31, leap ? 29 : 28, 31, 30, 31, 30, 31, 31, 30, 31, 30, 31]
        guard day <= monthDays[month - 1] else { return nil }

        var offsetStart = 19
        let fractional = bytes[offsetStart] == 46
        if fractional {
            offsetStart += 1
            let digitsStart = offsetStart
            while offsetStart < bytes.count, (48...57).contains(bytes[offsetStart]) {
                offsetStart += 1
            }
            guard (1...9).contains(offsetStart - digitsStart) else { return nil }
        }
        guard offsetStart < bytes.count else { return nil }
        switch bytes[offsetStart] {
        case 90: // Z, with no following data
            guard offsetStart + 1 == bytes.count else { return nil }
        case 43, 45: // Numeric offset, with exactly HH:MM.
            guard offsetStart + 6 == bytes.count, bytes[offsetStart + 3] == 58,
                  let zoneHour = number(offsetStart + 1, 2), zoneHour <= 23,
                  let zoneMinute = number(offsetStart + 4, 2), zoneMinute <= 59,
                  !(bytes[offsetStart] == 45 && zoneHour == 0 && zoneMinute == 0) else {
                // An unknown local offset is intentionally omitted by this display policy.
                return nil
            }
        default:
            return nil
        }
        guard let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: fractional).parse(raw) else {
            return nil
        }
        // Even a valid civil timestamp can cross the supported boundary
        // when interpreted with a numeric offset.
        var utc = Calendar(identifier: .gregorian)
        utc.timeZone = .gmt
        guard (1900...9999).contains(utc.component(.year, from: date)),
              utc.component(.era, from: date) == 1 else { return nil }
        return date
    }
}
