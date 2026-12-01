import LLMMonitorCore
import SwiftUI

enum Theme {
    static let cornerRadius: CGFloat = 10
    static let cardPadding: CGFloat = 10

    static func color(for health: SourceHealth) -> Color {
        switch health {
        case .online:
            return .green
        case .degraded:
            return .orange
        case .offline:
            return .red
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

    static func color(for quotaStatus: QuotaStatus, usedFraction: Double?) -> Color {
        switch quotaStatus {
        case .exhausted:
            return .red
        case .warning:
            return .orange
        case .ok:
            if let usedFraction, usedFraction >= 0.8 {
                return .orange
            }
            return .green
        case .unknown:
            return .secondary
        }
    }

    static func color(for thermal: ThermalLevel) -> Color {
        switch thermal {
        case .nominal:
            return .green
        case .fair:
            return .yellow
        case .serious:
            return .orange
        case .critical:
            return .red
        case .unknown:
            return .secondary
        }
    }

    static func color(for pressure: MemoryPressureLevel) -> Color {
        switch pressure {
        case .nominal:
            return .green
        case .warning:
            return .orange
        case .critical:
            return .red
        case .unknown:
            return .secondary
        }
    }

    static func utilizationColor(_ fraction: Double) -> Color {
        if fraction >= 0.9 {
            return .red
        }
        if fraction >= 0.72 {
            return .orange
        }
        return .accentColor
    }

    static func temperatureColor(_ celsius: Double) -> Color {
        if celsius >= 83 {
            return .red
        }
        if celsius >= 72 {
            return .orange
        }
        return .green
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
            return "Reset due"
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

    static func tabTitle(_ tab: DashboardTab) -> String {
        switch tab {
        case .overview: return "Overview"
        case .local: return "Local"
        case .remote: return "Remote"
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
        case .hermesDashboard: return "Agent Dashboard"
        case .healthJSON: return "Health JSON"
        }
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

struct MetricBar: View {
    let fraction: Double
    var tint: Color? = nil
    var height: CGFloat = 6

    private var clamped: Double {
        min(max(fraction.isFinite ? fraction : 0, 0), 1)
    }

    var body: some View {
        GeometryReader { proxy in
            let fillColor = tint ?? Theme.utilizationColor(clamped)
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(Color.primary.opacity(0.10))
                Capsule(style: .continuous)
                    .fill(fillColor)
                    .frame(width: max(clamped > 0 ? 4 : 0, proxy.size.width * clamped))
            }
        }
        .frame(height: height)
    }
}

struct SectionCard<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var trailing: AnyView? = nil
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                if let subtitle, !subtitle.isEmpty {
                    Text(subtitle)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                if let trailing {
                    trailing
                }
            }
            content()
        }
        .padding(Theme.cardPadding)
        .background(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .fill(Color(nsColor: .controlBackgroundColor).opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 1)
        )
    }
}

struct GPUSparklineView: View {
    let samples: [Double]
    var tint: Color = .accentColor
    var height: CGFloat = 34

    var body: some View {
        GeometryReader { proxy in
            let points = normalizedPoints(in: proxy.size)
            ZStack {
                if points.count >= 2 {
                    Path { path in
                        path.move(to: CGPoint(x: points.first!.x, y: proxy.size.height))
                        for point in points {
                            path.addLine(to: point)
                        }
                        path.addLine(to: CGPoint(x: points.last!.x, y: proxy.size.height))
                        path.closeSubpath()
                    }
                    .fill(
                        LinearGradient(
                            colors: [tint.opacity(0.28), tint.opacity(0.02)],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )

                    Path { path in
                        path.move(to: points[0])
                        for point in points.dropFirst() {
                            path.addLine(to: point)
                        }
                    }
                    .stroke(tint, style: StrokeStyle(lineWidth: 1.6, lineCap: .round, lineJoin: .round))
                } else {
                    Path { path in
                        let y = proxy.size.height * 0.5
                        path.move(to: CGPoint(x: 0, y: y))
                        path.addLine(to: CGPoint(x: proxy.size.width, y: y))
                    }
                    .stroke(Color.secondary.opacity(0.25), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                }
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
