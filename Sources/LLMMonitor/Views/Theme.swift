import LLMMonitorCore
import SwiftUI

struct VendorStyle: Sendable {
    let icon: String
    let color: Color
    let shortName: String
}

enum Theme {
    static let cornerRadius: CGFloat = 14
    static let smallCornerRadius: CGFloat = 10
    static let cardPadding: CGFloat = 13

    // Accent palette
    static let coolStart = Color(red: 0.14, green: 0.72, blue: 0.94)
    static let coolEnd = Color(red: 0.16, green: 0.84, blue: 0.65)
    static let warmStart = Color(red: 0.98, green: 0.74, blue: 0.18)
    static let warmEnd = Color(red: 0.96, green: 0.48, blue: 0.16)
    static let hotStart = Color(red: 0.98, green: 0.42, blue: 0.34)
    static let hotEnd = Color(red: 0.88, green: 0.18, blue: 0.25)

    static func color(for health: SourceHealth) -> Color {
        switch health {
        case .online:
            return Color(red: 0.18, green: 0.80, blue: 0.48)
        case .degraded:
            return .orange
        case .offline:
            return Color(red: 0.94, green: 0.28, blue: 0.30)
        case .unconfigured:
            return .secondary
        }
    }

    static func label(for health: SourceHealth) -> String {
        switch health {
        case .online:
            return "Online"
        case .degraded:
            return "Degraded"
        case .offline:
            return "Offline"
        case .unconfigured:
            return "Unconfigured"
        }
    }

    static func friendlyStatus(for snapshot: TelemetrySnapshot) -> (label: String, color: Color, icon: String) {
        let configured = snapshot.sources.filter { $0.health != .unconfigured }
        let offlineCount = configured.filter { $0.health == .offline }.count
        let onlineCount = configured.filter { $0.health == .online }.count

        switch snapshot.overallHealth {
        case .online:
            return ("All Systems Go", color(for: .online), "checkmark.seal.fill")
        case .degraded:
            if offlineCount > 0 && onlineCount > 0 {
                return ("Partial Signal", .orange, "antenna.radiowaves.left.and.right")
            }
            return ("Monitoring Live", coolStart, "waveform.path.ecg")
        case .offline:
            return ("Offline", color(for: .offline), "wifi.slash")
        case .unconfigured:
            if snapshot.local.gpu.available {
                return ("Monitoring Live", coolStart, "waveform.path.ecg")
            }
            return ("Ready to Connect", .secondary, "sparkles")
        }
    }

    static func isHealthyModelStatus(_ status: String) -> Bool {
        let normalized = status.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return normalized == "active"
            || normalized == "online"
            || normalized == "running"
            || normalized == "ready"
    }

    static func color(for quotaStatus: QuotaStatus, usedFraction: Double?) -> Color {
        switch quotaStatus {
        case .exhausted:
            return hotEnd
        case .warning:
            return warmEnd
        case .ok:
            if let usedFraction {
                if usedFraction >= 0.9 {
                    return hotStart
                }
                if usedFraction >= 0.75 {
                    return warmEnd
                }
            }
            return coolEnd
        case .unknown:
            return .secondary
        }
    }

    static func color(for paceStatus: QuotaPaceStatus) -> Color {
        switch paceStatus {
        case .onPace:
            return coolEnd
        case .aheadOfPace:
            return warmEnd
        case .exhausted:
            return hotEnd
        case .unknown:
            return .secondary
        }
    }

    static func paceTooltip(for pace: QuotaPaceAnalysis) -> String {
        let elapsedPct = Int((pace.elapsedFraction * 100.0).rounded())
        let usedPct = Int((pace.usedFraction * 100.0).rounded())
        return "Steady pace: \(elapsedPct)% of window elapsed vs \(usedPct)% used. Vertical tick shows steady burn."
    }

    static func color(for thermal: ThermalLevel) -> Color {
        switch thermal {
        case .nominal:
            return coolEnd
        case .fair:
            return warmStart
        case .serious:
            return warmEnd
        case .critical:
            return hotEnd
        case .unknown:
            return .secondary
        }
    }

    static func color(for pressure: MemoryPressureLevel) -> Color {
        switch pressure {
        case .nominal:
            return coolEnd
        case .warning:
            return warmEnd
        case .critical:
            return hotEnd
        case .unknown:
            return .secondary
        }
    }

    static func utilizationColor(_ fraction: Double) -> Color {
        let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        if clamped >= 0.85 {
            return hotStart
        }
        if clamped >= 0.65 {
            return warmEnd
        }
        return coolStart
    }

    static func metricGradient(for fraction: Double) -> LinearGradient {
        let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        let colors: [Color]
        if clamped >= 0.85 {
            colors = [hotStart, hotEnd]
        } else if clamped >= 0.65 {
            colors = [warmStart, warmEnd]
        } else {
            colors = [coolStart, coolEnd]
        }
        return LinearGradient(colors: colors, startPoint: .leading, endPoint: .trailing)
    }

    static func angularMetricGradient(for fraction: Double) -> AngularGradient {
        let clamped = min(max(fraction.isFinite ? fraction : 0, 0), 1)
        let colors: [Color]
        if clamped >= 0.85 {
            colors = [hotStart, hotEnd, hotStart]
        } else if clamped >= 0.65 {
            colors = [warmStart, warmEnd, warmStart]
        } else {
            colors = [coolStart, coolEnd, coolStart]
        }
        return AngularGradient(gradient: Gradient(colors: colors), center: .center)
    }

    static func temperatureColor(_ celsius: Double) -> Color {
        if celsius >= 82 {
            return hotEnd
        }
        if celsius >= 72 {
            return warmEnd
        }
        if celsius >= 62 {
            return warmStart
        }
        return coolEnd
    }

    static func vendorStyle(for rawID: String) -> VendorStyle {
        let key = rawID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if key.contains("anthropic") || key.contains("claude") {
            return VendorStyle(
                icon: "sparkles",
                color: Color(red: 0.88, green: 0.47, blue: 0.30),
                shortName: "Claude"
            )
        }
        if key.contains("openai") || key.contains("codex") || key.contains("chatgpt") {
            return VendorStyle(
                icon: "brain.head.profile",
                color: Color(red: 0.10, green: 0.72, blue: 0.56),
                shortName: "OpenAI"
            )
        }
        if key.contains("antigravity") || key == "agy" {
            return VendorStyle(
                icon: "atom",
                color: Color(red: 0.48, green: 0.42, blue: 0.96),
                shortName: "Antigravity"
            )
        }
        if key.contains("google") || key.contains("gemini") {
            return VendorStyle(
                icon: "diamond.fill",
                color: Color(red: 0.24, green: 0.56, blue: 0.98),
                shortName: "Gemini"
            )
        }
        if key.contains("xai") || key.contains("grok") {
            return VendorStyle(
                icon: "bolt.circle.fill",
                color: Color(red: 0.52, green: 0.58, blue: 0.68),
                shortName: "xAI"
            )
        }
        if key.contains("deepseek") {
            return VendorStyle(
                icon: "waveform.path.ecg",
                color: Color(red: 0.20, green: 0.46, blue: 0.95),
                shortName: "DeepSeek"
            )
        }
        if key.contains("cursor") {
            return VendorStyle(
                icon: "cursorarrow.rays",
                color: Color(red: 0.14, green: 0.74, blue: 0.78),
                shortName: "Cursor"
            )
        }
        if key.contains("opencode") || key.contains("omp") {
            return VendorStyle(
                icon: "terminal.fill",
                color: Color(red: 0.94, green: 0.60, blue: 0.16),
                shortName: "OpenCode"
            )
        }
        if key.contains("hermes") {
            return VendorStyle(
                icon: "paperplane.fill",
                color: Color(red: 0.68, green: 0.42, blue: 0.92),
                shortName: "Hermes"
            )
        }
        if key.contains("apple") {
            return VendorStyle(
                icon: "cpu.fill",
                color: coolStart,
                shortName: "Apple"
            )
        }
        if key.contains("nvidia") {
            return VendorStyle(
                icon: "memorychip.fill",
                color: Color(red: 0.46, green: 0.76, blue: 0.18),
                shortName: "NVIDIA"
            )
        }
        return VendorStyle(
            icon: "cloud.fill",
            color: .secondary,
            shortName: rawID.capitalized
        )
    }

    static func serviceTagColor(_ service: String) -> Color {
        let palette: [Color] = [
            Color(red: 0.16, green: 0.68, blue: 0.92),
            Color(red: 0.48, green: 0.44, blue: 0.96),
            Color(red: 0.14, green: 0.78, blue: 0.58),
            Color(red: 0.94, green: 0.56, blue: 0.18),
            Color(red: 0.88, green: 0.36, blue: 0.62),
            Color(red: 0.18, green: 0.74, blue: 0.76),
            Color(red: 0.68, green: 0.44, blue: 0.92)
        ]
        let hash = service.unicodeScalars.reduce(0) { ($0 &* 31) &+ Int($1.value) }
        return palette[abs(hash) % palette.count]
    }
}

enum Formatters {
    static func bytes(_ bytes: UInt64) -> String {
        let gib = Double(bytes) / 1_073_741_824.0
        if gib >= 1.0 {
            return String(format: "%.1f GiB", gib)
        }
        let mib = Double(bytes) / 1_048_576.0
        if mib >= 1.0 {
            return String(format: "%.0f MiB", mib)
        }
        let kib = Double(bytes) / 1024.0
        return String(format: "%.0f KiB", kib)
    }

    static func mib(_ mib: Double) -> String {
        let clamped = max(0, mib)
        if clamped >= 1024.0 {
            return String(format: "%.1f GiB", clamped / 1024.0)
        }
        return String(format: "%.0f MiB", clamped)
    }

    static func tokens(_ count: Int64) -> String {
        let absVal = Double(abs(count))
        let sign = count < 0 ? "-" : ""
        if absVal >= 1_000_000_000 {
            return String(format: "%@%.2fB", sign, absVal / 1_000_000_000.0)
        }
        if absVal >= 1_000_000 {
            return String(format: "%@%.1fM", sign, absVal / 1_000_000.0)
        }
        if absVal >= 1_000 {
            return String(format: "%@%.1fK", sign, absVal / 1_000.0)
        }
        return "\(count)"
    }

    static func currency(_ usd: Double) -> String {
        if usd >= 100 {
            return String(format: "$%.0f", usd)
        }
        if usd >= 0.01 || usd == 0 {
            return String(format: "$%.2f", usd)
        }
        return String(format: "$%.4f", usd)
    }

    static func percent(_ pct: Double, decimals: Int = 0) -> String {
        String(format: "%.\(decimals)f%%", pct)
    }

    static func remainingPercent(_ used: Double?) -> Double? {
        guard let used, used.isFinite else { return nil }
        return min(max((1.0 - used) * 100.0, 0), 100)
    }

    static func remainingText(status: QuotaStatus, usedFraction: Double?) -> String {
        if status == .exhausted {
            return "Limit hit"
        }
        guard let remaining = remainingPercent(usedFraction) else {
            return "N/A"
        }
        if remaining <= 0.5 {
            return "Limit hit"
        }
        return "\(Int(remaining.rounded()))% left"
    }

    static func latency(_ ms: Double?) -> String {
        guard let ms else { return "--" }
        if ms >= 1000 {
            return String(format: "%.1fs", ms / 1000.0)
        }
        return String(format: "%.0fms", ms)
    }

    static func relativeTime(_ date: Date?, now: Date = Date()) -> String {
        guard let date, date.timeIntervalSince1970 > 1 else {
            return "Never"
        }
        let delta = max(0, now.timeIntervalSince(date))
        if delta < 5 {
            return "Just now"
        }
        if delta < 60 {
            return "\(Int(delta))s ago"
        }
        if delta < 3600 {
            return "\(Int(delta / 60))m ago"
        }
        return "\(Int(delta / 3600))h ago"
    }

    static func resetCountdown(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let remaining = date.timeIntervalSince(now)
        if remaining <= 0 {
            return "Reset passed"
        }
        let totalMinutes = Int(remaining / 60)
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "Resets in \(days)d \(hours)h"
        }
        if hours > 0 {
            return "Resets in \(hours)h \(minutes)m"
        }
        if minutes > 0 {
            return "Resets in \(minutes)m"
        }
        return "Resets in <1m"
    }

    static func shortResetCountdown(_ date: Date?, now: Date = Date()) -> String? {
        guard let date else { return nil }
        let remaining = date.timeIntervalSince(now)
        if remaining <= 0 {
            return "Passed"
        }
        let totalMinutes = Int(remaining / 60)
        let days = totalMinutes / (60 * 24)
        let hours = (totalMinutes % (60 * 24)) / 60
        let minutes = totalMinutes % 60
        if days > 0 {
            return "\(days)d \(hours)h"
        }
        if hours > 0 {
            return "\(hours)h \(minutes)m"
        }
        if minutes > 0 {
            return "\(minutes)m"
        }
        return "<1m"
    }

    static func providerDisplayName(_ id: String) -> String {
        let key = id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        switch key {
        case "anthropic", "claude", "claude-code":
            return "Claude (Anthropic)"
        case "openai", "codex", "openai-codex", "chatgpt":
            return "OpenAI & Codex"
        case "antigravity", "agy":
            return "Antigravity (Gemini & 3P)"
        case "xai", "grok":
            return "xAI & Grok"
        case "opencode", "opencode-go":
            return "OpenCode Go"
        case "cursor":
            return "Cursor"
        case "deepseek":
            return "DeepSeek"
        case "google", "gemini":
            return "Google Gemini"
        default:
            return id
                .replacingOccurrences(of: "-", with: " ")
                .replacingOccurrences(of: "_", with: " ")
                .capitalized
        }
    }

    static func shortGPUName(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "NVIDIA GeForce ", with: "")
            .replacingOccurrences(of: "NVIDIA ", with: "")
            .replacingOccurrences(of: "Tesla ", with: "")
    }

    static func tabTitle(_ tab: DashboardTab) -> String {
        switch tab {
        case .overview: return "Overview"
        case .local: return "Local"
        case .remote: return "Fleet"
        case .cloud: return "Cloud"
        }
    }

    static func endpointKindTitle(_ kind: CustomRemoteEndpoint.Kind) -> String {
        switch kind {
        case .fleetDashboard: return "Fleet Dashboard"
        case .gateway: return "LLM Gateway"
        case .openAICompatible: return "OpenAI-Compatible"
        case .ollama: return "Ollama"
        case .vllm: return "vLLM"
        case .prometheusGPU: return "GPU Exporter (DCGM)"
        case .hermesDashboard: return "Agent Dashboard"
        case .healthJSON: return "Health JSON"
        }
    }

    struct QuotaWindowBadge: Sendable {
        let shortCode: String
        let fullLabel: String
        let icon: String
        let color: Color
        let sortRank: Int
    }

    static func quotaWindowBadge(for quota: CloudQuotaWindow, now: Date = Date()) -> QuotaWindowBadge {
        let combined = "\(quota.windowLabel) \(quota.label) \(quota.limitId)".lowercased()
        let tokens = combined.split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let joinedTokens = tokens.joined(separator: " ")

        func containsWholePhrase(_ phrase: String) -> Bool {
            (" " + joinedTokens + " ").contains(" " + phrase + " ")
        }

        if containsWholePhrase("5h") || containsWholePhrase("5 hour") || containsWholePhrase("5 hours")
            || containsWholePhrase("five hour") || combined.contains("five_hour")
            || combined.contains("five-hour") || containsWholePhrase("session") {
            return QuotaWindowBadge(
                shortCode: "5H",
                fullLabel: "5-Hour",
                icon: "clock.fill",
                color: Color(red: 0.10, green: 0.56, blue: 0.96),
                sortRank: 0
            )
        }

        if containsWholePhrase("24h") || containsWholePhrase("24 hour") || containsWholePhrase("24 hours")
            || containsWholePhrase("1d") || containsWholePhrase("1 day")
            || containsWholePhrase("one day") || combined.contains("one_day")
            || combined.contains("daily") || containsWholePhrase("today") {
            return QuotaWindowBadge(
                shortCode: "24H",
                fullLabel: "Daily",
                icon: "sun.max.fill",
                color: Color(red: 0.12, green: 0.72, blue: 0.64),
                sortRank: 0
            )
        }

        if containsWholePhrase("7d") || containsWholePhrase("7 day") || containsWholePhrase("7 days")
            || containsWholePhrase("seven day") || combined.contains("seven_day")
            || combined.contains("seven-day") || combined.contains("week") {
            return QuotaWindowBadge(
                shortCode: "7D",
                fullLabel: "Weekly",
                icon: "calendar",
                color: Color(red: 0.54, green: 0.36, blue: 0.96),
                sortRank: 1
            )
        }

        if containsWholePhrase("30d") || containsWholePhrase("30 day") || containsWholePhrase("30 days")
            || combined.contains("month") || combined.contains("billing") {
            return QuotaWindowBadge(
                shortCode: "30D",
                fullLabel: "Monthly",
                icon: "calendar.badge.clock",
                color: Color(red: 0.90, green: 0.55, blue: 0.14),
                sortRank: 2
            )
        }

        // Preserve any other explicit reported duration (for example "3 Day", "12 Hour", "15 Min")
        // instead of overriding it with time-until-reset heuristics.
        if let parsed = parseExplicitDuration(from: quota.windowLabel) ?? parseExplicitDuration(from: quota.label) {
            return parsed
        }

        if let resetsAt = quota.resetsAt {
            let hours = resetsAt.timeIntervalSince(now) / 3600.0
            if hours > 0 && hours <= 6.5 {
                return QuotaWindowBadge(
                    shortCode: "5H",
                    fullLabel: "5-Hour",
                    icon: "clock.fill",
                    color: Color(red: 0.10, green: 0.56, blue: 0.96),
                    sortRank: 0
                )
            }
            if hours > 6.5 && hours <= 26.0 {
                return QuotaWindowBadge(
                    shortCode: "24H",
                    fullLabel: "Daily",
                    icon: "sun.max.fill",
                    color: Color(red: 0.12, green: 0.72, blue: 0.64),
                    sortRank: 0
                )
            }
            if hours > 26.0 && hours <= 192.0 {
                return QuotaWindowBadge(
                    shortCode: "7D",
                    fullLabel: "Weekly",
                    icon: "calendar",
                    color: Color(red: 0.54, green: 0.36, blue: 0.96),
                    sortRank: 1
                )
            }
            if hours > 192.0 {
                return QuotaWindowBadge(
                    shortCode: "30D",
                    fullLabel: "Monthly",
                    icon: "calendar.badge.clock",
                    color: Color(red: 0.90, green: 0.55, blue: 0.14),
                    sortRank: 2
                )
            }
        }

        let fallbackCode = quota.windowLabel.isEmpty ? "LIMIT" : quota.windowLabel.uppercased()
        return QuotaWindowBadge(
            shortCode: String(fallbackCode.prefix(6)),
            fullLabel: quota.windowLabel.isEmpty ? "Window" : quota.windowLabel,
            icon: "gauge.with.dots.needle.67percent",
            color: .secondary,
            sortRank: 3
        )
    }

    static func shouldShowSecondaryQuotaLabel(_ rawLabel: String, badge: QuotaWindowBadge) -> Bool {
        let normalized = rawLabel.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !normalized.isEmpty else { return false }
        let redundant: Set<String> = [
            badge.shortCode.lowercased(),
            badge.fullLabel.lowercased(),
            "5-hour", "5 hour", "5h", "5h session", "5-hour session", "session",
            "7-day", "7 day", "7d", "weekly", "7d weekly", "7-day weekly",
            "monthly", "30d", "30-day", "30 day",
            "daily", "24h", "24-hour", "24 hour", "1d", "1-day", "1 day"
        ]
        return !redundant.contains(normalized)
    }

    private static func parseExplicitDuration(from raw: String) -> QuotaWindowBadge? {
        let lower = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !lower.isEmpty else { return nil }
        let pattern = #"\b(\d+)\s*(day|days|d|hour|hours|hr|hrs|h|min|mins|minute|minutes|m)\b"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: lower, range: NSRange(lower.startIndex..., in: lower)),
              let countRange = Range(match.range(at: 1), in: lower),
              let unitRange = Range(match.range(at: 2), in: lower),
              let count = Int(lower[countRange]),
              count > 0 else {
            return nil
        }

        let unit = String(lower[unitRange])
        if unit.hasPrefix("d") {
            let label = count == 1 ? "Daily" : "\(count)-Day"
            let code = count == 1 ? "24H" : "\(count)D"
            return QuotaWindowBadge(
                shortCode: code,
                fullLabel: label,
                icon: count == 1 ? "sun.max.fill" : "calendar",
                color: count == 1 ? Color(red: 0.12, green: 0.72, blue: 0.64) : Color(red: 0.54, green: 0.36, blue: 0.96),
                sortRank: count == 1 ? 0 : 1
            )
        }
        if unit.hasPrefix("h") {
            let label = count == 24 ? "Daily" : "\(count)-Hour"
            return QuotaWindowBadge(
                shortCode: "\(count)H",
                fullLabel: label,
                icon: count == 24 ? "sun.max.fill" : "clock.fill",
                color: count == 24 ? Color(red: 0.12, green: 0.72, blue: 0.64) : Color(red: 0.10, green: 0.56, blue: 0.96),
                sortRank: 0
            )
        }
        return QuotaWindowBadge(
            shortCode: "\(count)M",
            fullLabel: "\(count)-Min",
            icon: "clock.fill",
            color: Color(red: 0.10, green: 0.56, blue: 0.96),
            sortRank: 0
        )
    }
}

struct HealthBadge: View {
    let health: SourceHealth
    var compact: Bool = false

    var body: some View {
        HStack(spacing: 4) {
            Circle()
                .fill(Theme.color(for: health))
                .frame(width: 7, height: 7)
            if !compact {
                Text(Theme.label(for: health))
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
            }
        }
        .padding(.horizontal, compact ? 4 : 7)
        .padding(.vertical, 3)
        .background(
            Capsule(style: .continuous)
                .fill(Theme.color(for: health).opacity(0.14))
        )
    }
}

struct VendorBadgeView: View {
    let providerID: String
    var size: CGFloat = 22

    var body: some View {
        let style = Theme.vendorStyle(for: providerID)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .fill(style.color.opacity(0.16))
            RoundedRectangle(cornerRadius: size * 0.28, style: .continuous)
                .strokeBorder(style.color.opacity(0.32), lineWidth: 0.75)
            Image(systemName: style.icon)
                .font(.system(size: size * 0.50, weight: .semibold))
                .foregroundStyle(style.color)
        }
        .frame(width: size, height: size)
    }
}

struct MetricBar: View {
    let fraction: Double
    var tint: Color? = nil
    var height: CGFloat = 6
    var animated: Bool = true
    var paceMarkerFraction: Double? = nil

    private var clamped: Double {
        min(max(fraction.isFinite ? fraction : 0, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.09))

                if let tint {
                    Capsule(style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [tint.opacity(0.82), tint],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                        )
                        .frame(width: max(clamped > 0 ? max(height, 4) : 0, proxy.size.width * clamped))
                } else {
                    Capsule(style: .continuous)
                        .fill(Theme.metricGradient(for: clamped))
                        .frame(width: max(clamped > 0 ? max(height, 4) : 0, proxy.size.width * clamped))
                }
            }
            .overlay(alignment: .leading) {
                if let marker = paceMarkerFraction,
                   marker.isFinite,
                   (0.02...0.98).contains(marker),
                   proxy.size.width > 4 {
                    let markerX = min(max(proxy.size.width * marker, 1), proxy.size.width - 1)
                    RoundedRectangle(cornerRadius: 1, style: .continuous)
                        .fill(Color.primary.opacity(0.65))
                        .frame(width: 2, height: height + 4)
                        .offset(x: markerX - 1)
                }
            }
            .animation(animated ? .easeOut(duration: 0.35) : nil, value: clamped)
        }
        .frame(height: height)
    }
}

struct RadialGaugeView: View {
    let fraction: Double
    let valueText: String
    let label: String
    var size: CGFloat = 76
    var lineWidth: CGFloat = 6.5
    var customTint: Color? = nil

    private var clamped: Double {
        min(max(fraction.isFinite ? fraction : 0, 0), 1)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.primary.opacity(0.09), lineWidth: lineWidth)

            if let customTint {
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(
                        customTint,
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: clamped)
            } else {
                Circle()
                    .trim(from: 0, to: clamped)
                    .stroke(
                        Theme.metricGradient(for: clamped),
                        style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                    )
                    .rotationEffect(.degrees(-90))
                    .animation(.easeOut(duration: 0.4), value: clamped)
            }

            VStack(spacing: 1) {
                Text(valueText)
                    .font(.system(size: size * 0.23, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(label)
                    .font(.system(size: max(9, size * 0.12), weight: .medium))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                    .lineLimit(1)
            }
            .padding(.horizontal, lineWidth + 2)
        }
        .frame(width: size, height: size)
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var icon: String? = nil
    var accent: Color = Theme.coolStart
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 7) {
                if let icon {
                    ZStack {
                        RoundedRectangle(cornerRadius: 5, style: .continuous)
                            .fill(accent.opacity(0.15))
                        Image(systemName: icon)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(accent)
                    }
                    .frame(width: 20, height: 20)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text(title)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary.opacity(0.88))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }

                Spacer(minLength: 4)

                if let trailing {
                    trailing
                }
            }
            content()
        }
        .padding(Theme.cardPadding)
        .liquidGlassSurface(cornerRadius: Theme.cornerRadius)
    }
}

extension View {
    @ViewBuilder
    func liquidGlassSurface(cornerRadius: CGFloat = Theme.cornerRadius) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        self
            .background(
                shape.fill(Color(nsColor: .controlBackgroundColor).opacity(0.56))
            )
            .overlay(
                shape.strokeBorder(
                    LinearGradient(
                        colors: [
                            Color.white.opacity(0.16),
                            Color.primary.opacity(0.05)
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
            )
    }

    @ViewBuilder
    func liquidGlassControl<S: Shape>(
        in shape: S,
        tint: Color? = nil,
        interactive: Bool = true
    ) -> some View {
        if #available(macOS 26.0, *) {
            if let tint {
                self.glassEffect(.regular.tint(tint).interactive(interactive), in: shape)
            } else {
                self.glassEffect(.regular.interactive(interactive), in: shape)
            }
        } else {
            self.background(
                shape.fill(tint?.opacity(0.16) ?? Color.primary.opacity(0.06))
            )
        }
    }

    @ViewBuilder
    func liquidGlassCapsule(
        tint: Color? = nil,
        interactive: Bool = false
    ) -> some View {
        liquidGlassControl(in: Capsule(style: .continuous), tint: tint, interactive: interactive)
    }
}

struct GPUCardTile: View {
    let gpu: RemoteGPUDevice

    private var vramFraction: Double {
        gpu.vramTotalMiB > 0 ? min(max(gpu.vramUsedMiB / gpu.vramTotalMiB, 0), 1) : 0
    }

    private var utilFraction: Double {
        guard let util = gpu.utilizationPct else { return 0 }
        return min(max(util / 100.0, 0), 1)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            // Header: GPU index + Short model name + Utilization pill
            HStack(spacing: 5) {
                Text("GPU \(gpu.index)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 2)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.primary.opacity(0.08))
                    )

                Text(Formatters.shortGPUName(gpu.name))
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)
                    .truncationMode(.tail)

                Spacer(minLength: 2)

                if let util = gpu.utilizationPct {
                    let utilColor = Theme.utilizationColor(utilFraction)
                    Text(Formatters.percent(util))
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(utilColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(utilColor.opacity(0.15))
                        )
                } else {
                    Text("--%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }

            // VRAM bar + readout
            VStack(alignment: .leading, spacing: 3) {
                MetricBar(fraction: vramFraction, height: 5)
                HStack(spacing: 4) {
                    Text("\(Formatters.mib(gpu.vramUsedMiB)) / \(Formatters.mib(gpu.vramTotalMiB))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Spacer()
                    Text(Formatters.percent(vramFraction * 100))
                        .font(.caption2.monospacedDigit().weight(.medium))
                        .foregroundStyle(.tertiary)
                }
            }

            // Temp, power, SM clock telemetry row
            HStack(spacing: 6) {
                if let temp = gpu.tempC {
                    let tempColor = Theme.temperatureColor(temp)
                    HStack(spacing: 2) {
                        Image(systemName: "thermometer.medium")
                            .font(.system(size: 9))
                        Text(String(format: "%.0f°C", temp))
                            .font(.caption2.monospacedDigit().weight(.semibold))
                    }
                    .foregroundStyle(tempColor)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(tempColor.opacity(0.14))
                    )
                }

                if let power = gpu.powerDrawW {
                    HStack(spacing: 2) {
                        Image(systemName: "bolt.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                        if let cap = gpu.powerCapW, cap > 0 {
                            Text(String(format: "%.0f/%.0fW", power, cap))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else {
                            Text(String(format: "%.0fW", power))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                    .lineLimit(1)
                }

                Spacer(minLength: 0)

                if let clock = gpu.smClockMHz, clock > 0 {
                    Text(String(format: "%.0f MHz", clock))
                        .font(.system(size: 9.5).monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }

            // Bound service capsule tags
            if !gpu.boundServices.isEmpty {
                FlowLayout(spacing: 4) {
                    ForEach(gpu.boundServices, id: \.self) { service in
                        let tagColor = Theme.serviceTagColor(service)
                        Text(service)
                            .font(.system(size: 9.5, weight: .medium, design: .monospaced))
                            .foregroundStyle(tagColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(tagColor.opacity(0.14))
                            )
                            .lineLimit(1)
                    }
                }
            }
        }
        .padding(9)
        .background(
            RoundedRectangle(cornerRadius: Theme.smallCornerRadius, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.smallCornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }
}

struct QuotaProgressRow: View {
    let quota: CloudQuotaWindow
    var showProviderPrefix: Bool = false
    var now: Date = Date()

    private var isStale: Bool {
        guard let recorded = quota.recordedAt else { return false }
        return now.timeIntervalSince(recorded) > 86_400
    }

    private var barFraction: Double {
        if quota.status == .exhausted {
            return 1.0
        }
        return quota.usedFraction ?? 0
    }

    var body: some View {
        let statusColor = Theme.color(for: quota.status, usedFraction: quota.usedFraction)
        let remainingLabel = Formatters.remainingText(status: quota.status, usedFraction: quota.usedFraction)
        let windowBadge = Formatters.quotaWindowBadge(for: quota, now: now)
        let pace = QuotaPaceAnalyzer.analyze(quota, now: now)

        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 5) {
                HStack(spacing: 3) {
                    Image(systemName: windowBadge.icon)
                        .font(.system(size: 8.5, weight: .bold))
                    Text("\(windowBadge.shortCode) \(windowBadge.fullLabel)")
                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                        .monospacedDigit()
                }
                .foregroundStyle(windowBadge.color)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(
                    Capsule(style: .continuous)
                        .fill(windowBadge.color.opacity(0.15))
                )
                .overlay(
                    Capsule(style: .continuous)
                        .strokeBorder(windowBadge.color.opacity(0.28), lineWidth: 0.5)
                )
                .lineLimit(1)

                if showProviderPrefix {
                    Text(Formatters.providerDisplayName(quota.provider))
                        .font(.caption.weight(.semibold))
                        .lineLimit(1)
                }

                if shouldShowSecondaryLabel(quota.label, badge: windowBadge) {
                    Text(quota.label)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                if let pace, pace.status != .unknown {
                    let paceColor = Theme.color(for: pace.status)
                    Text(pace.shortLabel)
                        .font(.system(size: 9, weight: .semibold).monospacedDigit())
                        .foregroundStyle(paceColor)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(paceColor.opacity(0.13))
                        )
                        .lineLimit(1)
                        .help(Theme.paceTooltip(for: pace))
                }

                if isStale {
                    Text("Stale")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.orange)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.orange.opacity(0.14))
                        )
                        .help("Quota snapshot is older than 24 hours")
                }

                Spacer(minLength: 4)

                if let resetText = Formatters.resetCountdown(quota.resetsAt, now: now) {
                    Text(resetText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Text(remainingLabel)
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(statusColor)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 1.5)
                    .background(
                        Capsule(style: .continuous)
                            .fill(statusColor.opacity(0.15))
                    )
            }

            if quota.usedFraction != nil || quota.status == .exhausted {
                MetricBar(
                    fraction: barFraction,
                    tint: quota.status == .exhausted ? Theme.hotEnd : nil,
                    height: 5,
                    paceMarkerFraction: pace?.elapsedFraction
                )
            } else {
                MetricBar(fraction: 0, tint: .secondary, height: 4)
            }
        }
    }

    private func shouldShowSecondaryLabel(_ rawLabel: String, badge: Formatters.QuotaWindowBadge) -> Bool {
        Formatters.shouldShowSecondaryQuotaLabel(rawLabel, badge: badge)
    }
}

struct GPUSparklineView: View {
    let samples: [Double]
    var tint: Color = Theme.coolStart
    var height: CGFloat = 34

    var body: some View {
        Canvas { context, size in
            let points = normalizedPoints(in: size)
            if points.count >= 2 {
                var fillPath = Path()
                fillPath.move(to: CGPoint(x: points[0].x, y: size.height))
                for point in points {
                    fillPath.addLine(to: point)
                }
                fillPath.addLine(to: CGPoint(x: points[points.count - 1].x, y: size.height))
                fillPath.closeSubpath()

                let gradient = Gradient(colors: [tint.opacity(0.30), tint.opacity(0.02)])
                context.fill(
                    fillPath,
                    with: .linearGradient(
                        gradient,
                        startPoint: CGPoint(x: 0, y: 0),
                        endPoint: CGPoint(x: 0, y: size.height)
                    )
                )

                var strokePath = Path()
                strokePath.move(to: points[0])
                for point in points.dropFirst() {
                    strokePath.addLine(to: point)
                }
                context.stroke(
                    strokePath,
                    with: .color(tint),
                    style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round)
                )
            } else {
                var baselinePath = Path()
                let y = size.height * 0.5
                baselinePath.move(to: CGPoint(x: 0, y: y))
                baselinePath.addLine(to: CGPoint(x: size.width, y: y))
                context.stroke(
                    baselinePath,
                    with: .color(Color.secondary.opacity(0.22)),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                )
            }
        }
        .frame(height: height)
    }

    private func normalizedPoints(in size: CGSize) -> [CGPoint] {
        guard !samples.isEmpty, size.width > 0, size.height > 0 else {
            return []
        }
        let values = samples.count == 1 ? [samples[0], samples[0]] : samples
        let stepX = size.width / CGFloat(max(values.count - 1, 1))
        let usableHeight = max(size.height - 4, 1)

        return values.enumerated().map { idx, val in
            let clamped = min(max(val, 0), 100) / 100.0
            let x = CGFloat(idx) * stepX
            let y = size.height - 2 - (CGFloat(clamped) * usableHeight)
            return CGPoint(x: x, y: y)
        }
    }
}

struct FlowLayout: Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxWidth = proposal.width ?? .infinity
        var currentX: CGFloat = 0
        var currentY: CGFloat = 0
        var lineHeight: CGFloat = 0
        var measuredWidth: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > 0 && currentX + size.width > maxWidth {
                currentX = 0
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            currentX += size.width
            measuredWidth = max(measuredWidth, currentX)
            currentX += spacing
            lineHeight = max(lineHeight, size.height)
        }

        let totalHeight = subviews.isEmpty ? 0 : currentY + lineHeight
        let finalWidth = maxWidth.isFinite ? maxWidth : measuredWidth
        return CGSize(width: finalWidth, height: totalHeight)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var currentX = bounds.minX
        var currentY = bounds.minY
        var lineHeight: CGFloat = 0

        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if currentX > bounds.minX && currentX + size.width > bounds.maxX {
                currentX = bounds.minX
                currentY += lineHeight + spacing
                lineHeight = 0
            }
            subview.place(
                at: CGPoint(x: currentX, y: currentY),
                proposal: ProposedViewSize(size)
            )
            currentX += size.width + spacing
            lineHeight = max(lineHeight, size.height)
        }
    }
}
