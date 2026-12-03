import XCTest
@testable import ClaudeUsageBar

final class UsageModelTests: XCTestCase {
    func testUltraPayloadHasNoSessionLimitAndExposesFable() throws {
        let json = """
        {"five_hour": null, "seven_day": {"utilization": 40.0, "resets_at": "2026-12-07T16:59:59Z"},
         "limits": [
          {"kind": "weekly_all", "group": "weekly", "percent": 40, "resets_at": "2026-12-07T16:59:59Z", "scope": null},
          {"kind": "weekly_scoped", "group": "weekly", "percent": 33, "resets_at": "2026-12-07T16:59:59Z",
           "scope": {"model": {"id": null, "display_name": "Fable"}, "surface": null}}
         ]}
        """
        let usage = try JSONDecoder().decode(UsageResponse.self, from: Data(json.utf8))
        XCTAssertFalse(usage.hasSessionLimit)
        XCTAssertEqual(usage.scopedWeekly?.scopeName, "Fable")
        XCTAssertEqual(usage.scopedWeekly?.percent, 33)
    }

    func testMaxPayloadHasSessionLimit() throws {
        let json = """
        {"five_hour": {"utilization": 12.0, "resets_at": "2026-12-02T20:00:00Z"},
         "limits": [
          {"kind": "session", "group": "session", "percent": 12, "resets_at": "2026-12-02T20:00:00Z", "scope": null},
          {"kind": "weekly_all", "group": "weekly", "percent": 40, "resets_at": "2026-12-07T16:59:59Z", "scope": null}
         ]}
        """
        let usage = try JSONDecoder().decode(UsageResponse.self, from: Data(json.utf8))
        XCTAssertTrue(usage.hasSessionLimit)
    }

    func testLegacyPayloadWithoutLimitsFallsBackToFiveHourBucket() throws {
        let json = """
        {"five_hour": {"utilization": 5.0, "resets_at": "2026-12-02T20:00:00Z"}}
        """
        let usage = try JSONDecoder().decode(UsageResponse.self, from: Data(json.utf8))
        XCTAssertTrue(usage.hasSessionLimit)
    }

    func testHistoryPointsWithoutScopedValueStillDecode() throws {
        let json = """
        {"id": "6F9619FF-8B86-D011-B42D-00C04FC964FF", "timestamp": 0, "pct5h": 0.1, "pct7d": 0.4}
        """
        let point = try JSONDecoder().decode(UsageDataPoint.self, from: Data(json.utf8))
        XCTAssertNil(point.pctScoped)
    }

    func testResetDateParsesTimestampWithoutTimezoneAsUTC() throws {
        let bucket = UsageBucket(
            utilization: 25.0,
            resetsAt: "2026-03-05T18:00:00"
        )

        XCTAssertEqual(bucket.resetsAtDate, date("2026-03-05T18:00:00Z"))
    }

    func testReconcileKeepsPreviousResetWhenServerTemporarilyDropsIt() throws {
        let previousReset = date("2026-03-05T18:00:00Z")
        let previous = usageResponse(
            fiveHour: UsageBucket(utilization: 88.0, resetsAt: iso(previousReset))
        )
        let current = usageResponse(
            fiveHour: UsageBucket(utilization: 89.0, resetsAt: nil)
        )

        let reconciled = current.reconciled(
            with: previous,
            now: date("2026-03-05T17:30:00Z")
        )

        XCTAssertEqual(reconciled.fiveHour?.resetsAtDate, previousReset)
    }

    func testReconcileAdvancesResetAfterRolloverWhenServerDropsIt() throws {
        let previousReset = date("2026-03-05T18:00:00Z")
        let previous = usageResponse(
            fiveHour: UsageBucket(utilization: 100.0, resetsAt: iso(previousReset))
        )
        let current = usageResponse(
            fiveHour: UsageBucket(utilization: 2.0, resetsAt: "not-a-date")
        )

        let reconciled = current.reconciled(
            with: previous,
            now: date("2026-03-05T18:05:00Z")
        )

        XCTAssertEqual(reconciled.fiveHour?.resetsAtDate, date("2026-03-05T23:00:00Z"))
    }

    func testReconcilePreservesValidServerReset() throws {
        let previous = usageResponse(
            fiveHour: UsageBucket(utilization: 100.0, resetsAt: "2026-03-05T18:00:00Z")
        )
        let current = usageResponse(
            fiveHour: UsageBucket(utilization: 2.0, resetsAt: "2026-03-05T22:00:00Z")
        )

        let reconciled = current.reconciled(
            with: previous,
            now: date("2026-03-05T18:05:00Z")
        )

        XCTAssertEqual(reconciled.fiveHour?.resetsAtDate, date("2026-03-05T22:00:00Z"))
    }

    private func usageResponse(fiveHour: UsageBucket? = nil) -> UsageResponse {
        UsageResponse(
            fiveHour: fiveHour,
            sevenDay: nil,
            sevenDayOpus: nil,
            sevenDaySonnet: nil,
            sevenDayDesign: nil,
            limits: nil,
            extraUsage: nil
        )
    }

    private func date(_ value: String) -> Date {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let date = formatter.date(from: value) {
            return date
        }

        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: value)!
    }

    private func iso(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}
