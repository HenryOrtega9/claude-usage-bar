import Foundation

struct UsageResponse: Codable {
    let fiveHour: UsageBucket?
    let sevenDay: UsageBucket?
    let sevenDayOpus: UsageBucket?
    let sevenDaySonnet: UsageBucket?
    let sevenDayDesign: UsageBucket?
    let limits: [LimitEntry]?
    let extraUsage: ExtraUsage?

    enum CodingKeys: String, CodingKey {
        case fiveHour = "five_hour"
        case sevenDay = "seven_day"
        case sevenDayOpus = "seven_day_opus"
        case sevenDaySonnet = "seven_day_sonnet"
        case sevenDayDesign = "seven_day_omelette"
        case limits
        case extraUsage = "extra_usage"
    }

    /// True when the plan reports a 5-hour session limit (Pro, Max). Ultra
    /// reports only weekly limits, so this is false there.
    var hasSessionLimit: Bool {
        if let limits, !limits.isEmpty {
            return limits.contains { $0.kind == "session" }
        }
        return fiveHour != nil
    }

    /// The first per-model weekly limit (currently Fable), if any.
    var scopedWeekly: LimitEntry? {
        limits?.first { $0.kind == "weekly_scoped" }
    }

    func reconciled(with previous: UsageResponse?, now: Date = Date()) -> UsageResponse {
        UsageResponse(
            fiveHour: fiveHour?.reconciled(
                with: previous?.fiveHour,
                resetInterval: 5 * 60 * 60,
                now: now
            ),
            sevenDay: sevenDay?.reconciled(
                with: previous?.sevenDay,
                resetInterval: 7 * 24 * 60 * 60,
                now: now
            ),
            sevenDayOpus: sevenDayOpus?.reconciled(
                with: previous?.sevenDayOpus,
                resetInterval: 7 * 24 * 60 * 60,
                now: now
            ),
            sevenDaySonnet: sevenDaySonnet?.reconciled(
                with: previous?.sevenDaySonnet,
                resetInterval: 7 * 24 * 60 * 60,
                now: now
            ),
            sevenDayDesign: sevenDayDesign?.reconciled(
                with: previous?.sevenDayDesign,
                resetInterval: 7 * 24 * 60 * 60,
                now: now
            ),
            limits: limits?.map { entry in
                let match = previous?.limits?.first {
                    $0.kind == entry.kind && $0.scopeName == entry.scopeName
                }
                return entry.reconciled(with: match, now: now)
            },
            extraUsage: extraUsage
        )
    }
}

/// Entry in the `limits` array, the breakdown the Claude apps display
/// (session, weekly all-models, and per-model scoped weekly limits).
struct LimitEntry: Codable {
    let kind: String?
    let group: String?
    let percent: Double?
    let resetsAt: String?
    let scope: LimitScope?

    enum CodingKeys: String, CodingKey {
        case kind
        case group
        case percent
        case scope
        case resetsAt = "resets_at"
    }

    var scopeName: String? {
        scope?.model?.displayName ?? scope?.surface?.displayName
    }

    var bucket: UsageBucket {
        UsageBucket(utilization: percent, resetsAt: resetsAt)
    }

    var displayLabel: String {
        switch kind {
        case "session": return "Current Session"
        case "weekly_all": return "7-Day (All Models)"
        default:
            if let scopeName { return "7-Day \(scopeName)" }
            return "7-Day (Other)"
        }
    }

    func reconciled(with previous: LimitEntry?, now: Date) -> LimitEntry {
        let interval: TimeInterval = kind == "session"
            ? 5 * 60 * 60
            : 7 * 24 * 60 * 60
        let reconciledBucket = bucket.reconciled(
            with: previous?.bucket,
            resetInterval: interval,
            now: now
        )
        return LimitEntry(
            kind: kind,
            group: group,
            percent: percent,
            resetsAt: reconciledBucket.resetsAt,
            scope: scope
        )
    }
}

struct LimitScope: Codable {
    let model: LimitScopeEntity?
    let surface: LimitScopeEntity?
}

struct LimitScopeEntity: Codable {
    let id: String?
    let displayName: String?

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
    }
}

struct UsageBucket: Codable {
    let utilization: Double?
    let resetsAt: String?

    enum CodingKeys: String, CodingKey {
        case utilization
        case resetsAt = "resets_at"
    }

    var resetsAtDate: Date? {
        Self.parseResetDate(from: resetsAt)
    }

    func reconciled(with previous: UsageBucket?, resetInterval: TimeInterval, now: Date) -> UsageBucket {
        guard resetsAtDate == nil else { return self }
        guard let previousDate = previous?.resetsAtDate else { return self }

        let resolvedDate = Self.nextResetDate(
            from: previousDate,
            resetInterval: resetInterval,
            now: now
        )

        return UsageBucket(
            utilization: utilization,
            resetsAt: Self.resetString(from: resolvedDate)
        )
    }

    private static func parseResetDate(from value: String?) -> Date? {
        guard let value, !value.isEmpty else { return nil }

        let isoFormatters: [ISO8601DateFormatter.Options] = [
            [.withInternetDateTime, .withFractionalSeconds],
            [.withInternetDateTime]
        ]

        for options in isoFormatters {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = options
            if let date = formatter.date(from: value) {
                return date
            }
        }

        let fallbackPatterns = [
            "yyyy-MM-dd'T'HH:mm:ss.SSSSSS",
            "yyyy-MM-dd'T'HH:mm:ss.SSS",
            "yyyy-MM-dd'T'HH:mm:ss"
        ]

        for pattern in fallbackPatterns {
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(secondsFromGMT: 0)
            formatter.dateFormat = pattern
            if let date = formatter.date(from: value) {
                return date
            }
        }

        return nil
    }

    private static func nextResetDate(from previous: Date, resetInterval: TimeInterval, now: Date) -> Date {
        guard resetInterval > 0 else { return previous }
        guard previous <= now else { return previous }

        let elapsed = now.timeIntervalSince(previous)
        let stepCount = floor(elapsed / resetInterval) + 1
        return previous.addingTimeInterval(stepCount * resetInterval)
    }

    private static func resetString(from date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.string(from: date)
    }
}

struct ExtraUsage: Codable {
    let isEnabled: Bool
    let utilization: Double?
    let usedCredits: Double?
    let monthlyLimit: Double?

    enum CodingKeys: String, CodingKey {
        case isEnabled = "is_enabled"
        case utilization
        case usedCredits = "used_credits"
        case monthlyLimit = "monthly_limit"
    }

    /// API returns credits in minor units (cents); convert to dollars.
    var usedCreditsAmount: Double? {
        usedCredits.map { $0 / 100.0 }
    }

    var monthlyLimitAmount: Double? {
        monthlyLimit.map { $0 / 100.0 }
    }

    static let currencyFormatter: NumberFormatter = {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = "USD"
        f.maximumFractionDigits = 2
        f.minimumFractionDigits = 2
        return f
    }()

    static func formatUSD(_ amount: Double) -> String {
        currencyFormatter.string(from: NSNumber(value: amount))
            ?? String(format: "$%.2f", amount)
    }
}
