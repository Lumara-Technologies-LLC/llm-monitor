import LLMMonitorCore
import SwiftUI

struct CloudUsageSectionView: View {
    let cloud: CloudTelemetry
    let config: AppConfig

    @State private var showSelfHostedToolRows: Bool = false

    private var cloudModels: [CloudModelUsageSummary] {
        cloud.modelBreakdown.filter(\.isCloud)
    }

    private var selfHostedToolModels: [CloudModelUsageSummary] {
        cloud.modelBreakdown.filter { !$0.isCloud }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !config.enableCloudUsage {
                SectionCard(title: "Cloud Usage") {
                    Text("Cloud usage monitoring is disabled in Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                kpiCard
                providerQuotasCard
                modelBreakdownCard
            }
        }
    }

    private var kpiCard: some View {
        SectionCard(
            title: "Cloud Usage KPIs (Cloud-Only)",
            subtitle: "Excludes local & fleet calls"
        ) {
            HStack(spacing: 10) {
                kpiItem(label: "24h Req", value: "\(cloud.totalRequests24h)")
                kpiItem(label: "24h Input", value: Formatters.tokens(cloud.totalInputTokens24h))
                kpiItem(label: "24h Output", value: Formatters.tokens(cloud.totalOutputTokens24h))
                kpiItem(label: "24h Cost", value: Formatters.currency(cloud.totalEstimatedCostUSD24h))
                kpiItem(label: "7d Cost", value: Formatters.currency(cloud.totalEstimatedCostUSD7d))
            }
        }
    }

    private var providerQuotasCard: some View {
        SectionCard(
            title: "Providers & Quotas",
            subtitle: "\(cloud.providers.count) providers"
        ) {
            if cloud.providers.isEmpty {
                Text("No cloud provider telemetry available.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(cloud.providers) { provider in
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                HealthBadge(health: provider.health, compact: true)
                                Text(provider.displayName)
                                    .font(.callout.weight(.semibold))
                                if let latency = provider.reachabilityLatencyMs {
                                    Text(Formatters.latency(latency))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer()
                                if provider.requests24h > 0 || provider.tokens24h > 0 {
                                    Text("\(provider.requests24h) req · \(Formatters.tokens(provider.tokens24h))")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                if provider.estimatedCostUSD24h > 0 {
                                    Text(Formatters.currency(provider.estimatedCostUSD24h))
                                        .font(.caption2.monospacedDigit().weight(.medium))
                                }
                            }

                            if !provider.quotas.isEmpty {
                                VStack(alignment: .leading, spacing: 5) {
                                    ForEach(provider.quotas) { quota in
                                        quotaRow(quota)
                                    }
                                }
                                .padding(.leading, 12)
                            }
                        }

                        if provider.id != cloud.providers.last?.id {
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
    }

    private func quotaRow(_ quota: CloudQuotaWindow) -> some View {
        let color = Theme.color(for: quota.status, usedFraction: quota.usedFraction)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                Text(quota.label)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                if quota.windowLabel != quota.label && !quota.windowLabel.isEmpty {
                    Text(quota.windowLabel)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                Spacer()
                if let resetText = Formatters.resetCountdown(quota.resetsAt) {
                    Text(resetText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Text(quota.usedFraction.map { Formatters.percent($0 * 100) } ?? "N/A")
                    .font(.caption.monospacedDigit().weight(.semibold))
                    .foregroundStyle(color)
            }

            if let used = quota.usedFraction {
                MetricBar(fraction: used, tint: color, height: 5)
            } else {
                MetricBar(fraction: 0, tint: .secondary, height: 4)
            }
        }
    }

    private var modelBreakdownCard: some View {
        SectionCard(
            title: "Per-Model & Tool Breakdown",
            subtitle: "\(cloudModels.count) cloud"
        ) {
            if cloudModels.isEmpty && selfHostedToolModels.isEmpty {
                Text("No local AI tool usage recorded in the last 7 days.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    if cloudModels.isEmpty {
                        Text("No cloud model calls in the last 7 days.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(cloudModels.prefix(12)) { row in
                            modelRow(row, isNonCloud: false)
                        }
                    }

                    if !selfHostedToolModels.isEmpty {
                        Divider().opacity(0.4)
                        Button {
                            showSelfHostedToolRows.toggle()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: showSelfHostedToolRows ? "chevron.down" : "chevron.right")
                                    .font(.caption2)
                                Text("Non-Cloud Tool Calls Excluded from KPIs (\(selfHostedToolModels.count))")
                                    .font(.caption2.weight(.medium))
                                Spacer()
                            }
                            .foregroundStyle(.secondary)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if showSelfHostedToolRows {
                            ForEach(selfHostedToolModels.prefix(10)) { row in
                                modelRow(row, isNonCloud: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func modelRow(_ row: CloudModelUsageSummary, isNonCloud: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 6) {
                Text(row.model)
                    .font(.caption.weight(.medium))
                    .lineLimit(1)
                Text(row.sourceTool)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
                if isNonCloud {
                    Text("Local/Fleet")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                }
                Spacer()
                if row.estimatedCostUSD24h > 0 {
                    Text(Formatters.currency(row.estimatedCostUSD24h))
                        .font(.caption2.monospacedDigit().weight(.medium))
                }
            }

            HStack(spacing: 8) {
                Text("\(row.provider)")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                if row.requests24h > 0 {
                    Text("24h: \(row.requests24h) req")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if row.requests7d > 0 {
                    Text("7d: \(row.requests7d) req")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                let tok24h = row.inputTokens24h + row.outputTokens24h
                if tok24h > 0 {
                    Text("\(Formatters.tokens(tok24h)) tok")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                Spacer()
                if let tps = row.avgTokensPerSec {
                    Text(String(format: "%.1f tok/s", tps))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if let ttft = row.avgTTFTMs {
                    Text(String(format: "TTFT %.0fms", ttft))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 2)
    }

    private func kpiItem(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
