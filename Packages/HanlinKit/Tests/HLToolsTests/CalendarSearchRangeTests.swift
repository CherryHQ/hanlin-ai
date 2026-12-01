import Foundation
import Testing
import HLTools

@Test func calendarToolUsesWholeLocalDaysAndOverlappingEvents() throws {
    let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
    for (day, hours) in [("2026-03-08", 23), ("2026-11-01", 25)] {
        let range = try CalendarSearchRange(start: day, end: day, timeZone: zone)
        let start = try #require(range.start)
        let end = try #require(range.endExclusive)
        #expect(end.timeIntervalSince(start) == Double(hours * 3600))
        #expect(range.contains(end.addingTimeInterval(-1)))
        #expect(!range.contains(end))
        #expect(!range.contains(nil))
        #expect(range.overlaps(start: start.addingTimeInterval(-3600), end: end))
        #expect(!range.overlaps(start: start.addingTimeInterval(-3600), end: start))
    }
}

@Test func calendarToolRejectsInvalidDatesWithoutBroadeningSearch() throws {
    for (first, last) in [("2026-02-30", ""), ("2026-1-01", ""), ("2026-01-05", "2026-01-04")] {
        #expect(throws: CalendarSearchRange.Failure.self) { try CalendarSearchRange(start: first, end: last) }
    }
    #expect(try CalendarSearchRange(start: nil, end: nil).contains(nil))
}
