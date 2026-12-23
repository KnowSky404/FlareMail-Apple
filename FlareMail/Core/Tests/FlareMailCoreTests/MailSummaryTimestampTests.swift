import Foundation
import Testing
@testable import FlareMailCore

@Test func summaryTimestampRejectsNormalizationAndTrailingData() throws {
    let invalid = [
        "2026-02-31T10:00:00Z", "2025-02-29T10:00:00Z", "1900-02-29T10:00:00Z",
        "2026-04-31T10:00:00Z", "2026-01-00T10:00:00Z", "0000-01-01T10:00:00Z",
        "2026-13-01T10:00:00Z", "2026-01-01T24:00:00Z", "2026-01-01T10:60:00Z",
        "2026-01-01T10:00:60Z", "2026-01-01T10:00:00Zjunk", "2026-01-01T10:00:00Z\n",
        "2026-01-01T10:00:00", "2026-01-01T10:00:00.Z", "2026-01-01T10:00:00.1234567890Z",
        "2026-01-01T10:00:00+24:00", "2026-01-01T10:00:00+01:60",
        "2026-01-01T10:00:00-00:00", "2026-01-01T10:00:00+0100", "not-a-date",
        "1582-10-10T00:00:00Z", "1899-12-31T23:59:59Z",
        "1900-01-01T00:00:00+01:00", "9999-12-31T23:59:59-01:00",
        String(repeating: "9", count: 100)
    ]
    for value in invalid { #expect(MailSummaryTimestamp.parse(value) == nil, "Must not normalize or guess an invalid timestamp") }
}

@Test func summaryTimestampPreservesValidDatesFractionalSecondsAndOffsets() throws {
    let base = try #require(MailSummaryTimestamp.parse("2026-02-28T10:00:00Z"))
    #expect(MailSummaryTimestamp.parse("2026-02-28T15:30:00+05:30") == base)
    #expect(MailSummaryTimestamp.parse("2026-02-28T05:00:00-05:00") == base)
    #expect(MailSummaryTimestamp.parse("2026-02-28T10:00:00+00:00") == base)
    let fractional = try #require(MailSummaryTimestamp.parse("2026-02-28T10:00:00.125Z"))
    #expect(abs(fractional.timeIntervalSince(base) - 0.125) < 0.0001)
    #expect(MailSummaryTimestamp.parse("2024-02-29T23:59:59Z") != nil)
    #expect(MailSummaryTimestamp.parse("2000-02-29T00:00:00Z") != nil)
    #expect(MailSummaryTimestamp.parse("2025-01-01T10:00:00Z") != nil)
    #expect(MailSummaryTimestamp.parse("1900-01-01T00:00:00Z") != nil)
    #expect(MailSummaryTimestamp.parse("9999-12-31T23:59:59Z") != nil)
    #expect(MailSummaryTimestamp.parse("1900-01-01T01:00:00+01:00") ==
            MailSummaryTimestamp.parse("1900-01-01T00:00:00Z"))
}
