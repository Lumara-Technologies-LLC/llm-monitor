import LLMMonitorCore
import SwiftUI

struct CloudUsageSectionView: View {
    let cloud: CloudTelemetry
    let config: AppConfig

    @State private var showAllCloudModels: Bool = false
    @State private var showSelfHostedToolRows: Bool = false

    private var providersWithQuotas: [CloudProviderSummary] {
        cloud.providers.filter { !$0.quotas.isEmpty }
    }

    private var reachabilityOnlyProviders: [CloudProviderSummary] {
        cloud.providers.filter { $0.quotas.isEmpty }
    }

    private var cloudModels: [CloudModelUsageSummary] {
        cloud.modelBreakdown.filter(\.isCloud)
    }

    private var selfHostedToolModels: [CloudModelUsageSummary] {
        cloud.modelBreakdown.filter { !$0.isCloud }
    }

    private var totalQuotaWindows: Int {
        providersWithQuotas.reduce(0) { $0 + $1.quotas.count }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !config.enableCloudUsage {
                SectionCard(
                    title: "Limits & Cloud",
                    icon: "cloud.fill",
                    accent: .secondary
                ) {
                    Text("Cloud usage and quota monitoring is disabled in Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                modelLimitsHeroCard
                if !reachabilityOnlyProviders.isEmpty {
                    otherMonitoredProvidersCard
                }
                kpiCard
                modelBreakdownCard
            }
        }
    }

    private var modelLimitsHeroCard: some View {
        SectionCard(
            title: "Model Limits & Quotas",
            subtitle: providersWithQuotas.isEmpty
                ? "No active quota windows"
                : "\(providersWithQuotas.count) providers · \(totalQuotaWindows) windows",
            icon: "gauge.with.dots.needle.67percent",
            accent: Theme.coolStart,
            trailing: AnyView(
                HStack(spacing: 4) {
                    windowLegendPill(code: "5H", label: "Session", color: Color(red: 0.10, green: 0.56, blue: 0.96))
                    windowLegendPill(code: "7D", label: "Weekly", color: Color(red: 0.54, green: 0.36, blue: 0.96))
                }
            )
        ) {
            if providersWithQuotas.isEmpty {
                Text("No active subscription or rate-limit windows found in local tool telemetry yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(providersWithQuotas) { provider in
                        VStack(alignment: .leading, spacing: 7) {
                            HStack(spacing: 8) {
                                VendorBadgeView(providerID: provider.id, size: 24)

                                VStack(alignment: .leading, spacing: 1) {
                                    Text(resolvedProviderName(provider))
                                        .font(.callout.weight(.semibold))
                                        .lineLimit(1)

                                    HStack(spacing: 6) {
                                        if let latency = provider.reachabilityLatencyMs {
                                            HStack(spacing: 3) {
                                                Circle()
                                                    .fill(Theme.color(for: provider.health))
                                                    .frame(width: 5.5, height: 5.5)
                                                Text(Formatters.latency(latency))
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                        } else {
                                            HStack(spacing: 3) {
                                                Circle()
                                                    .fill(Theme.color(for: provider.health))
                                                    .frame(width: 5.5, height: 5.5)
                                                Text(Theme.label(for: provider.health))
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                            }
                                        }

                                        if provider.requests24h > 0 || provider.tokens24h > 0 {
                                            Text("· \(provider.requests24h) req · \(Formatters.tokens(provider.tokens24h)) tok")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                    }
                                }

                                Spacer(minLength: 4)

                                if provider.estimatedCostUSD24h > 0 {
                                    Text("\(Formatters.currency(provider.estimatedCostUSD24h)) / 24h")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 6)
                                        .padding(.vertical, 2)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(Color.primary.opacity(0.06))
                                        )
                                }
                            }

                            VStack(alignment: .leading, spacing: 7) {
                                let sortedQuotas = provider.quotas.sorted { lhs, rhs in
                                    let lb = Formatters.quotaWindowBadge(for: lhs).sortRank
                                    let rb = Formatters.quotaWindowBadge(for: rhs).sortRank
                                    if lb != rb { return lb < rb }
                                    return lhs.label < rhs.label
                                }
                                ForEach(sortedQuotas) { quota in
                                    QuotaProgressRow(quota: quota)
                                }
                            }
                            .padding(.leading, 32)
                        }

                        if provider.id != providersWithQuotas.last?.id {
                            Divider().opacity(0.35)
                        }
                    }
                }
            }
        }
    }

    private var otherMonitoredProvidersCard: some View {
        SectionCard(
            title: "Other Monitored Providers",
            subtitle: "API reachable · pay-as-you-go / no local quota window",
            icon: "network",
            accent: .secondary
        ) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(reachabilityOnlyProviders) { provider in
                    HStack(spacing: 8) {
                        VendorBadgeView(providerID: provider.id, size: 20)

                        Text(resolvedProviderName(provider))
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)

                        Spacer()

                        if provider.requests24h > 0 {
                            Text("\(provider.requests24h) req")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        if provider.estimatedCostUSD24h > 0 {
                            Text(Formatters.currency(provider.estimatedCostUSD24h))
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.primary)
                        }

                        HStack(spacing: 4) {
                            Circle()
                                .fill(Theme.color(for: provider.health))
                                .frame(width: 6, height: 6)
                            if let latency = provider.reachabilityLatencyMs {
                                Text(Formatters.latency(latency))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            } else {
                                Text(Theme.label(for: provider.health))
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Theme.color(for: provider.health).opacity(0.12))
                        )
                    }
                }
            }
        }
    }

    private var kpiCard: some View {
        SectionCard(
            title: "Cloud Usage KPIs (Cloud-Only)",
            subtitle: "Excludes local & fleet calls",
            icon: "chart.line.uptrend.xyaxis",
            accent: Theme.coolEnd
        ) {
            HStack(spacing: 8) {
                kpiItem(label: "24h Req", value: "\(cloud.totalRequests24h)")
                kpiItem(label: "24h Input", value: Formatters.tokens(cloud.totalInputTokens24h))
                kpiItem(label: "24h Output", value: Formatters.tokens(cloud.totalOutputTokens24h))
                kpiItem(label: "24h Cost", value: Formatters.currency(cloud.totalEstimatedCostUSD24h))
                kpiItem(label: "7d Cost", value: Formatters.currency(cloud.totalEstimatedCostUSD7d))
            }
        }
    }

    private var modelBreakdownCard: some View {
        let visibleModels = showAllCloudModels ? cloudModels : Array(cloudModels.prefix(10))

        return SectionCard(
            title: "Per-Model & Tool Breakdown",
            subtitle: "\(cloudModels.count) cloud model\(cloudModels.count == 1 ? "" : "s")",
            icon: "list.bullet.rectangle.portrait.fill",
            accent: Color(red: 0.48, green: 0.42, blue: 0.96),
            trailing: cloudModels.count > 10
                ? AnyView(
                    Button(showAllCloudModels ? "Show less" : "Show all (\(cloudModels.count))") {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            showAllCloudModels.toggle()
                        }
                    }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.borderless)
                )
                : nil
        ) {
            if cloudModels.isEmpty && selfHostedToolModels.isEmpty {
                Text("No local AI tool usage recorded in the last 7 days.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    if cloudModels.isEmpty {
                        Text("No cloud model calls in the last 7 days.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(visibleModels) { row in
                            modelRow(row, isNonCloud: false)
                        }

                        if cloudModels.count > 10 && !showAllCloudModels {
                            Button {
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    showAllCloudModels = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    Text("Show all \(cloudModels.count) models")
                                        .font(.caption2.weight(.medium))
                                    Image(systemName: "chevron.down")
                                        .font(.system(size: 9, weight: .semibold))
                                }
                                .foregroundStyle(Theme.coolStart)
                                .padding(.top, 2)
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    if !selfHostedToolModels.isEmpty {
                        Divider().opacity(0.35)
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                showSelfHostedToolRows.toggle()
                            }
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
                            ForEach(selfHostedToolModels) { row in
                                modelRow(row, isNonCloud: true)
                            }
                        }
                    }
                }
            }
        }
    }

    private func windowLegendPill(code: String, label: String, color: Color) -> some View {
        Text("\(code) \(label)")
            .font(.system(size: 9, weight: .bold, design: .rounded))
            .foregroundStyle(color)
            .padding(.horizontal, 5.5)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(color.opacity(0.13))
            )
    }

    private func resolvedProviderName(_ provider: CloudProviderSummary) -> String {
        let trimmed = provider.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? Formatters.providerDisplayName(provider.id) : trimmed
    }

    private func modelRow(_ row: CloudModelUsageSummary, isNonCloud: Bool) -> some View {
        VStack(alignment: .leading, spacing: 2.5) {
            HStack(spacing: 6) {
                VendorBadgeView(providerID: row.provider, size: 16)

                Text(row.model)
                    .font(.caption.weight(.semibold))
                    .lineLimit(1)

                Text(row.sourceTool)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1)
                    .background(
                        RoundedRectangle(cornerRadius: 4, style: .continuous)
                            .fill(Color.primary.opacity(0.06))
                    )

                if isNonCloud {
                    Text("Local/Fleet")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.orange)
                }

                Spacer()

                if row.estimatedCostUSD24h > 0 {
                    Text(Formatters.currency(row.estimatedCostUSD24h))
                        .font(.caption2.monospacedDigit().weight(.semibold))
                }
            }

            HStack(spacing: 8) {
                Text(Formatters.providerDisplayName(row.provider))
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)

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
            .padding(.leading, 22)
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
        .padding(.horizontal, 8)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 7, style: .continuous)
                .fill(Color.primary.opacity(0.035))
        )
    }
}
