import Foundation

public enum QuotaPaceStatus: Sendable, Equatable {
    case onPace(bufferPct: Int)
    case aheadOfPace(earlySeconds: TimeInterval)
    case exhausted
    case unknown
}

public struct QuotaPaceAnalysis: Sendable, Equatable {
    public let windowDurationSeconds: TimeInterval
    public let elapsedFraction: Double
    public let usedFraction: Double
    public let paceDelta: Double
    public let status: QuotaPaceStatus
    public let shortLabel: String

    public init(
        windowDurationSeconds: TimeInterval,
        elapsedFraction: Double,
        usedFraction: Double,
        paceDelta: Double,
        status: QuotaPaceStatus,
        shortLabel: String
    ) {
        self.windowDurationSeconds = windowDurationSeconds
        self.elapsedFraction = elapsedFraction
        self.usedFraction = usedFraction
        self.paceDelta = paceDelta
        self.status = status
        self.shortLabel = shortLabel
    }
}

public enum QuotaPaceAnalyzer: Sendable {
    public static func inferWindowDurationSeconds(for quota: CloudQuotaWindow) -> TimeInterval? {
        let combined = "\(quota.windowLabel) \(quota.label) \(quota.limitId)".lowercased()

        if containsCode(combined, "5h")
            || combined.contains("5-hour")
            || combined.contains("5 hour")
            || combined.contains("five_hour")
            || combined.contains("five-hour")
            || combined.contains("session") {
            return 5 * 3600
        }

        if containsCode(combined, "24h")
            || combined.contains("daily")
            || containsCode(combined, "1d")
            || combined.contains("today") {
            return 24 * 3600
        }

        if containsCode(combined, "7d")
            || combined.contains("7-day")
            || combined.contains("7 day")
            || combined.contains("seven_day")
            || combined.contains("seven-day")
            || combined.contains("week") {
            return 7 * 24 * 3600
        }

        if containsCode(combined, "30d")
            || combined.contains("30-day")
            || combined.contains("30 day")
            || combined.contains("month")
            || combined.contains("billing") {
            return 30 * 24 * 3600
        }

        return nil
    }

    public static func analyze(_ quota: CloudQuotaWindow, now: Date = Date()) -> QuotaPaceAnalysis? {
        guard let resetsAt = quota.resetsAt,
              let windowDuration = inferWindowDurationSeconds(for: quota) else {
            return nil
        }

        let remaining = resetsAt.timeIntervalSince(now)
        guard remaining > 0, remaining <= windowDuration * 1.15 else {
            return nil
        }

        let elapsed = max(0, windowDuration - remaining)
        let elapsedFraction = min(max(elapsed / windowDuration, 0), 1)

        let finiteUsed = quota.usedFraction.flatMap { $0.isFinite ? $0 : nil }
        let isUsedExhausted = (finiteUsed ?? 0) >= 0.995
        if quota.status == .exhausted || isUsedExhausted {
            let used = min(max(finiteUsed ?? 1.0, 0), 1)
            return QuotaPaceAnalysis(
                windowDurationSeconds: windowDuration,
                elapsedFraction: elapsedFraction,
                usedFraction: used,
                paceDelta: used - elapsedFraction,
                status: .exhausted,
                shortLabel: "Limit hit"
            )
        }

        guard let rawUsed = finiteUsed, rawUsed >= 0 else {
            return nil
        }

        let used = min(max(rawUsed, 0), 1)
        let delta = used - elapsedFraction

        if delta <= 0.05 {
            let bufferPct = max(0, Int(((-delta) * 100.0).rounded()))
            let shortLabel = bufferPct >= 3 ? "On pace · +\(bufferPct)%" : "On pace"
            return QuotaPaceAnalysis(
                windowDurationSeconds: windowDuration,
                elapsedFraction: elapsedFraction,
                usedFraction: used,
                paceDelta: delta,
                status: .onPace(bufferPct: bufferPct),
                shortLabel: shortLabel
            )
        }

        if elapsed >= 60 && used > 0.05 {
            let burnRatePerSec = used / elapsed
            let timeToFull = (1.0 - used) / burnRatePerSec
            let early = max(0, remaining - timeToFull)
            if early >= 300 {
                return QuotaPaceAnalysis(
                    windowDurationSeconds: windowDuration,
                    elapsedFraction: elapsedFraction,
                    usedFraction: used,
                    paceDelta: delta,
                    status: .aheadOfPace(earlySeconds: early),
                    shortLabel: "Hot · ~\(formatShortDuration(early)) early"
                )
            } else {
                let deltaPct = Int((delta * 100.0).rounded())
                return QuotaPaceAnalysis(
                    windowDurationSeconds: windowDuration,
                    elapsedFraction: elapsedFraction,
                    usedFraction: used,
                    paceDelta: delta,
                    status: .aheadOfPace(earlySeconds: early),
                    shortLabel: "Hot · +\(deltaPct)%"
                )
            }
        }

        let deltaPct = Int((delta * 100.0).rounded())
        return QuotaPaceAnalysis(
            windowDurationSeconds: windowDuration,
            elapsedFraction: elapsedFraction,
            usedFraction: used,
            paceDelta: delta,
            status: .aheadOfPace(earlySeconds: 0),
            shortLabel: "Hot · +\(deltaPct)%"
        )
    }

    public static func formatShortDuration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else {
            return "<1m"
        }
        if seconds < 60 {
            return "<1m"
        }
        let totalMinutes = max(1, Int((seconds / 60.0).rounded()))
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60

        if days > 0 {
            return hours > 0 ? "\(days)d \(hours)h" : "\(days)d"
        }
        if hours > 0 {
            return minutes > 0 ? "\(hours)h \(minutes)m" : "\(hours)h"
        }
        return "\(minutes)m"
    }

    private static func containsCode(_ text: String, _ code: String) -> Bool {
        var searchStart = text.startIndex
        while let range = text.range(of: code, range: searchStart..<text.endIndex) {
            let beforeOK: Bool
            if range.lowerBound == text.startIndex {
                beforeOK = true
            } else {
                let prev = text[text.index(before: range.lowerBound)]
                beforeOK = !(prev.isASCII && (prev.isNumber || prev.isLetter))
            }
            if beforeOK {
                return true
            }
            searchStart = range.upperBound
        }
        return false
    }
}
