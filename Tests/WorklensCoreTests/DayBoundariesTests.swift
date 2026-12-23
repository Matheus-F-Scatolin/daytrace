import Foundation
import Testing
@testable import WorklensCore

private let zone = TimeZone(identifier: "UTC")!

@Suite("Day boundaries")
struct DayBoundariesTests {
    @Test("a day shifts across a month boundary")
    func shift() {
        #expect(DayBoundaries.shift(day: "2026-09-01", by: -1, timeZone: zone) == "2026-08-31")
        #expect(DayBoundaries.shift(day: "2026-08-31", by: 1, timeZone: zone) == "2026-09-01")
        #expect(DayBoundaries.shift(day: "not-a-day", by: 1, timeZone: zone) == nil)
    }

    @Test("a kept formatter never answers for another time zone, from any thread")
    func zonesStayApart() async {
        let tokyo = TimeZone(identifier: "Asia/Tokyo")!
        let evening = Date(timeIntervalSince1970: 1_757_516_820)
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<200 {
                group.addTask {
                    DayBoundaries.dayString(evening, timeZone: zone) == "2025-09-10"
                        && DayBoundaries.dayString(evening, timeZone: tokyo) == "2025-09-11"
                }
            }
            for await right in group { #expect(right) }
        }
    }
}
