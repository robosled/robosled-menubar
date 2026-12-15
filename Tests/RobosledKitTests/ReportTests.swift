import Foundation
import Testing
@testable import RobosledKit

@Suite struct ReportTests {
    // Mutation: spell the `longest_s` key `longest`; the fixture no longer decodes, red.
    @Test func theCapturedReportDecodes() throws {
        let report = try JSONDecoder().decode(Report.self, from: Fixture.data("report.json"))
        let raw = try Fixture.object("report.json")
        let waits = try #require(raw["waits"] as? [String: Any])
        #expect(report.runs == (raw["runs"] as? NSNumber)?.int64Value)
        #expect(report.medianWaitS == (waits["median_s"] as? NSNumber)?.doubleValue)
        #expect(report.longestWaitS == (waits["longest_s"] as? NSNumber)?.doubleValue)
        #expect(report.runs > 0)
        // The fixture waited under a second, so both are 0; distinct values tell the keys apart.
        // Mutation: swap the median and longest keys; red here only.
        let waited = try Fixture.data("report.json") { $0["waits"] = waits.merging(["median_s": 12.5, "longest_s": 90]) { $1 } }
        let w = try JSONDecoder().decode(Report.self, from: waited)
        #expect(w.medianWaitS == 12.5 && w.longestWaitS == 90)
        let other = try Fixture.data("report.json") { $0["schema"] = 2 }
        #expect(throws: OtherSchema.self) { try JSONDecoder().decode(Report.self, from: other) }
    }
}
