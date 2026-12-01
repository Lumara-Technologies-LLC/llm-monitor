import LLMMonitorCore
import SwiftUI

struct FloatingWidgetView: View {
    @Bindable var viewModel: MonitorViewModel

    private var snapshot: TelemetrySnapshot { viewModel.snapshot }
    private var isCompact: Bool { viewModel.config.floatingWidgetCompact }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 6 : 9) {
            headerRow

            if isCompact {
                compactSummaryRows
            } else {
                expandedContent
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            Circle()
                .fill(Theme.color(for: snapshot.overallHealth))
                .frame(width: 7, height: 7)

            Text("LLMMonitor")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)

            if viewModel.isRefreshing {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.75)
            } else if let updated = viewModel.lastUpdated {
                Text(Formatters.relativeTime(updated))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            Button {
                Task { await viewModel.refreshNow() }
            } label: {
                Image(systemName: "arrow.clockwise")
                    .font(.caption2.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Refresh Now")

            Button {
                viewModel.setFloatingWidgetCompact(!isCompact)
            } label: {
                Image(systemName: isCompact ? "rectangle.expand.vertical" : "rectangle.compress.vertical")
                    .font(.caption2.weight(.medium))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help(isCompact ? "Expand Widget" : "Compact Widget")

            Button {
                viewModel.isFloatingWidgetVisible = false
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2.weight(.semibold))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.secondary)
            .help("Hide Floating Widget")
        }
    }

    private var compactSummaryRows: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Row 1: Local GPU + Unified RAM
            HStack(spacing: 6) {
                Image(systemName: "cpu")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Text("Local")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                let gpu = snapshot.local.gpu
                if gpu.available {
                    Text("GPU \(Formatters.percent(gpu.deviceUtilizationPct))")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0))
                } else {
                    Text("GPU --%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if gpu.unifiedMemoryTotalBytes > 0 {
                    Text("· RAM \(Formatters.bytes(gpu.unifiedMemoryUsedBytes))/\(Formatters.bytes(gpu.unifiedMemoryTotalBytes))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            // Row 2: Remote Fleet
            HStack(spacing: 6) {
                Image(systemName: "server.rack")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Text("Fleet")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                let remote = snapshot.remote
                if remote.totalGPUs > 0 {
                    let vramPct = remote.totalVRAMTotalMiB > 0
                        ? (remote.totalVRAMUsedMiB / remote.totalVRAMTotalMiB) * 100.0
                        : 0
                    Text("\(remote.totalGPUs)G \(Formatters.percent(vramPct))")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                    Text("· \(Int(remote.totalPowerDrawW.rounded()))W")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if remote.maxTempC > 0 {
                        Text("· \(Int(remote.maxTempC.rounded()))°C")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(Theme.temperatureColor(remote.maxTempC))
                    }
                    Text("· \(remote.activeModels.count)M")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else {
                    Text("Offline")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }

            // Row 3: Cloud 24h tokens/cost + lowest remaining quota pill
            HStack(spacing: 6) {
                Image(systemName: "cloud")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .frame(width: 12)
                Text("Cloud")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                let cloud = snapshot.cloud
                let totalTok = cloud.totalInputTokens24h + cloud.totalOutputTokens24h
                Text("\(Formatters.tokens(totalTok)) · \(Formatters.currency(cloud.totalEstimatedCostUSD24h))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                if let lowest = lowestRemainingQuota {
                    let remainingPct = max(0, (1.0 - (lowest.usedFraction ?? 0)) * 100.0)
                    let pillColor = Theme.color(for: lowest.status, usedFraction: lowest.usedFraction)
                    Text(lowest.status == .exhausted || remainingPct <= 0.5 ? "0% left" : "\(Int(remainingPct.rounded()))% left")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(pillColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Capsule().fill(pillColor.opacity(0.16)))
                }
            }
        }
    }

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Local GPU + Sparkline
            VStack(alignment: .leading, spacing: 4) {
                let gpu = snapshot.local.gpu
                HStack(spacing: 6) {
                    Text(gpu.name)
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    Text(gpu.available ? "GPU \(Formatters.percent(gpu.deviceUtilizationPct))" : "GPU --%")
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(gpu.available ? Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0) : .secondary)
                    if gpu.unifiedMemoryTotalBytes > 0 {
                        Text("· \(Formatters.bytes(gpu.unifiedMemoryUsedBytes))/\(Formatters.bytes(gpu.unifiedMemoryTotalBytes))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                GPUSparklineView(
                    samples: snapshot.local.utilizationHistory,
                    tint: Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0),
                    height: 24
                )
            }

            Divider().opacity(0.35)

            // Remote Fleet Hosts + Active Models
            VStack(alignment: .leading, spacing: 4) {
                let remote = snapshot.remote
                HStack {
                    Text("Remote Fleet")
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    if remote.totalGPUs > 0 {
                        Text("\(remote.totalGPUs) GPUs · \(Int(remote.totalPowerDrawW.rounded()))W · \(Int(remote.maxTempC.rounded()))°C")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    } else {
                        Text("Offline")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                ForEach(remote.hosts.prefix(2)) { host in
                    let frac = host.vramTotalMiB > 0 ? host.vramUsedMiB / host.vramTotalMiB : 0
                    HStack(spacing: 6) {
                        Text(host.host)
                            .font(.caption2)
                            .frame(width: 72, alignment: .leading)
                            .lineLimit(1)
                        MetricBar(fraction: frac, height: 5)
                        Text("\(Formatters.percent(frac * 100))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .frame(width: 34, alignment: .trailing)
                    }
                }

                if !remote.activeModels.isEmpty {
                    Text(remote.activeModels.prefix(3).map(\.model).joined(separator: " · "))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Divider().opacity(0.35)

            // Top Cloud Quotas
            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("Cloud Quotas")
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    let totalTok = snapshot.cloud.totalInputTokens24h + snapshot.cloud.totalOutputTokens24h
                    Text("24h: \(Formatters.tokens(totalTok)) · \(Formatters.currency(snapshot.cloud.totalEstimatedCostUSD24h))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if topCloudQuotas.isEmpty {
                    Text("No active quota windows")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(topCloudQuotas.prefix(3)) { quota in
                        let used = quota.usedFraction ?? 0
                        let color = Theme.color(for: quota.status, usedFraction: quota.usedFraction)
                        HStack(spacing: 6) {
                            Text("\(quota.provider) · \(quota.label)")
                                .font(.caption2)
                                .lineLimit(1)
                            Spacer()
                            MetricBar(fraction: used, tint: color, height: 4)
                                .frame(width: 68)
                            Text(quota.usedFraction.map { Formatters.percent($0 * 100) } ?? "N/A")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(color)
                                .frame(width: 34, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private var allQuotas: [CloudQuotaWindow] {
        snapshot.cloud.providers.flatMap(\.quotas)
    }

    private var lowestRemainingQuota: CloudQuotaWindow? {
        allQuotas
            .filter { $0.usedFraction != nil }
            .max { ($0.usedFraction ?? 0) < ($1.usedFraction ?? 0) }
    }

    private var topCloudQuotas: [CloudQuotaWindow] {
        allQuotas
            .sorted { lhs, rhs in
                let lu = lhs.usedFraction ?? -1
                let ru = rhs.usedFraction ?? -1
                if lu != ru { return lu > ru }
                return lhs.provider < rhs.provider
            }
    }
}
