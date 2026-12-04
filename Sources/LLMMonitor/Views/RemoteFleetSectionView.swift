import LLMMonitorCore
import SwiftUI

struct RemoteFleetSectionView: View {
    let remote: RemoteTelemetry
    let config: AppConfig
    let sources: [SourceStatus]
    let onOpenSettings: () -> Void
    let onRefresh: () -> Void

    @State private var collapsedHostIDs: Set<String> = []

    private var remoteSources: [SourceStatus] {
        sources.filter { $0.scope == .remote }
    }

    private var hasConfiguredRemote: Bool {
        !config.fleetDashboardURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || config.customEndpoints.contains(where: \.enabled)
    }

    private var offlineRemoteDiagnostics: [SourceStatus] {
        remoteSources.filter { $0.health == .offline || $0.health == .degraded }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !config.enableRemoteFleet {
                SectionCard(
                    title: "GPUs & Remote Fleet",
                    icon: "server.rack",
                    accent: .secondary
                ) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Remote fleet monitoring is currently disabled in Settings.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Button("Open Settings") {
                            onOpenSettings()
                        }
                        .controlSize(.small)
                    }
                }
            } else if !hasConfiguredRemote && remote.totalGPUs == 0 && remote.directNodes.isEmpty {
                unconfiguredFleetCard
            } else {
                if remote.totalGPUs == 0 && !offlineRemoteDiagnostics.isEmpty {
                    offlineDiagnosticCard
                }

                if remote.totalGPUs > 0 || remote.requests24h > 0 || remote.requests7d > 0 {
                    fleetSummaryCard
                }

                if !remote.hosts.isEmpty {
                    hostsAndGPUsCard
                }

                if !remote.activeModels.isEmpty {
                    activeModelsCard
                }

                if !remote.lanes.isEmpty {
                    gatewayLanesCard
                }

                if !remote.usageByModel24h.isEmpty || !remote.sidecarUsage24h.isEmpty {
                    topModelsAndSidecarsCard
                }

                if !remote.directNodes.isEmpty {
                    directNodesCard
                }
            }
        }
    }

    private var unconfiguredFleetCard: some View {
        SectionCard(
            title: "Connect Your GPU Fleet",
            subtitle: "Monitor remote NVIDIA GPUs, VRAM, thermals, and serving nodes",
            icon: "server.rack",
            accent: Theme.coolStart
        ) {
            VStack(alignment: .leading, spacing: 10) {
                Text("Add a Fleet Dashboard URL, a DCGM Prometheus GPU exporter, or direct vLLM / Ollama / OpenAI-compatible servers to inspect live GPU utilization, VRAM, temperatures, and active models.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                HStack(spacing: 8) {
                    Button {
                        onOpenSettings()
                    } label: {
                        Label("Configure Fleet", systemImage: "slider.horizontal.3")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        onRefresh()
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var offlineDiagnosticCard: some View {
        SectionCard(
            title: "Fleet Signal Offline",
            subtitle: "Unable to reach configured remote endpoints",
            icon: "exclamationmark.triangle.fill",
            accent: .orange
        ) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(offlineRemoteDiagnostics) { source in
                    HStack(alignment: .top, spacing: 6) {
                        Circle()
                            .fill(Theme.color(for: source.health))
                            .frame(width: 6, height: 6)
                            .padding(.top, 4)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(source.name)
                                .font(.caption.weight(.semibold))
                            Text(source.message ?? Theme.label(for: source.health))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                HStack(spacing: 8) {
                    Button {
                        onRefresh()
                    } label: {
                        Label("Retry", systemImage: "arrow.clockwise")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Button {
                        onOpenSettings()
                    } label: {
                        Label("Configure Fleet", systemImage: "gearshape")
                    }
                    .controlSize(.small)
                }
            }
        }
    }

    private var fleetSummaryCard: some View {
        let vramTotal = max(remote.totalVRAMTotalMiB, 1)
        let vramFraction = remote.totalVRAMTotalMiB > 0 ? remote.totalVRAMUsedMiB / vramTotal : 0

        return SectionCard(
            title: "Fleet Overview",
            subtitle: remote.fleetMode.map { "Mode: \($0)" } ?? "\(remote.hosts.count) host\(remote.hosts.count == 1 ? "" : "s")",
            icon: "square.stack.3d.up.fill",
            accent: Color(red: 0.46, green: 0.76, blue: 0.18),
            trailing: AnyView(
                HStack(spacing: 6) {
                    if remote.alertsCount > 0 {
                        Label("\(remote.alertsCount) alert\(remote.alertsCount == 1 ? "" : "s")", systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(Color.red.opacity(0.14)))
                    }
                    Text("\(remote.totalGPUs) GPUs")
                        .font(.caption.monospacedDigit().weight(.bold))
                        .foregroundStyle(Theme.coolStart)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2.5)
                        .background(Capsule(style: .continuous).fill(Theme.coolStart.opacity(0.14)))
                }
            )
        ) {
            if remote.totalGPUs > 0 {
                HStack(alignment: .center, spacing: 14) {
                    RadialGaugeView(
                        fraction: vramFraction,
                        valueText: Formatters.percent(vramFraction * 100),
                        label: "VRAM",
                        size: 76,
                        lineWidth: 6.5
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("\(Formatters.mib(remote.totalVRAMUsedMiB)) / \(Formatters.mib(remote.totalVRAMTotalMiB))")
                                .font(.callout.monospacedDigit().weight(.semibold))
                            Spacer()
                        }

                        MetricBar(fraction: vramFraction, height: 6)

                        FlowLayout(spacing: 10) {
                            kpiMini(
                                icon: "bolt.fill",
                                text: remote.totalPowerCapW > 0
                                    ? String(format: "%.0f / %.0fW", remote.totalPowerDrawW, remote.totalPowerCapW)
                                    : String(format: "%.0fW", remote.totalPowerDrawW),
                                color: .secondary
                            )
                            if remote.maxTempC > 0 {
                                kpiMini(
                                    icon: "thermometer.medium",
                                    text: String(format: "Max %.0f°C", remote.maxTempC),
                                    color: Theme.temperatureColor(remote.maxTempC)
                                )
                            }
                            if remote.totalPowerDrawW > 0 && config.electricityRateCentsPerKWh > 0 {
                                let powerCost = PowerCostCalculator.estimate(
                                    watts: remote.totalPowerDrawW,
                                    centsPerKWh: config.electricityRateCentsPerKWh
                                )
                                kpiMini(
                                    icon: "dollarsign.circle.fill",
                                    text: "\(PowerCostCalculator.formatHourly(powerCost.usdPerHour)) · \(PowerCostCalculator.formatMonthly(powerCost.usdPerMonth))",
                                    color: Theme.coolEnd
                                )
                                .help("\(PowerCostCalculator.formatDaily(powerCost.usdPerDay)) @ \(String(format: "%.2f", config.electricityRateCentsPerKWh))¢/kWh")
                            }
                        }
                    }
                }
            }

            Divider().opacity(0.35)

            HStack(spacing: 10) {
                kpiItem(label: "24h Req", value: "\(remote.requests24h)")
                    .help("7d total: \(remote.requests7d) requests")
                kpiItem(
                    label: "24h Tokens",
                    value: Formatters.tokens(remote.inputTokens24h + remote.outputTokens24h)
                )
                .help("In: \(Formatters.tokens(remote.inputTokens24h)) · Out: \(Formatters.tokens(remote.outputTokens24h))")
                kpiItem(
                    label: "Success",
                    value: remote.successRatePct.map { Formatters.percent($0, decimals: 1) } ?? "--"
                )
                kpiItem(
                    label: "Cache",
                    value: remote.gatewayCachedRatioPct.map { Formatters.percent($0, decimals: 1) } ?? "--"
                )
            }
        }
    }

    private var hostsAndGPUsCard: some View {
        SectionCard(
            title: "Hosts & GPUs",
            subtitle: "\(remote.hosts.count) host\(remote.hosts.count == 1 ? "" : "s") · \(remote.totalGPUs) GPUs",
            icon: "memorychip.fill",
            accent: Theme.coolStart
        ) {
            VStack(alignment: .leading, spacing: 12) {
                ForEach(remote.hosts) { host in
                    let vramFraction = host.vramTotalMiB > 0 ? host.vramUsedMiB / host.vramTotalMiB : 0
                    let isExpanded = !collapsedHostIDs.contains(host.id)

                    VStack(alignment: .leading, spacing: 8) {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                if isExpanded {
                                    collapsedHostIDs.insert(host.id)
                                } else {
                                    collapsedHostIDs.remove(host.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 7) {
                                Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                    .font(.caption2.weight(.bold))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 10)

                                Image(systemName: "server.rack")
                                    .font(.caption)
                                    .foregroundStyle(Theme.coolStart)

                                Text(host.host)
                                    .font(.callout.weight(.semibold))

                                Text("\(host.gpuCount) GPU\(host.gpuCount == 1 ? "" : "s")")
                                    .font(.caption2.weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 1.5)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(Color.primary.opacity(0.06))
                                    )

                                Spacer()

                                Text("\(Formatters.mib(host.vramUsedMiB)) / \(Formatters.mib(host.vramTotalMiB))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)

                                if host.powerDrawW > 0 {
                                    Text(String(format: "%.0fW", host.powerDrawW))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }

                                if host.maxTempC > 0 {
                                    let tempColor = Theme.temperatureColor(host.maxTempC)
                                    Text(String(format: "%.0f°C", host.maxTempC))
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(tempColor)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1.5)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(tempColor.opacity(0.14))
                                        )
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        MetricBar(fraction: vramFraction, height: 5)

                        if isExpanded && !host.devices.isEmpty {
                            LazyVGrid(
                                columns: [
                                    GridItem(.flexible(), spacing: 8),
                                    GridItem(.flexible(), spacing: 8)
                                ],
                                spacing: 8
                            ) {
                                ForEach(host.devices) { gpu in
                                    GPUCardTile(gpu: gpu)
                                }
                            }
                            .padding(.top, 2)
                        }
                    }

                    if host.id != remote.hosts.last?.id {
                        Divider().opacity(0.35)
                    }
                }
            }
        }
    }

    private var activeModelsCard: some View {
        SectionCard(
            title: "Active Fleet Models",
            subtitle: "\(remote.activeModels.count) serving",
            icon: "cube.transparent.fill",
            accent: Theme.coolEnd
        ) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(remote.activeModels) { model in
                    let healthy = Theme.isHealthyModelStatus(model.status)
                    let dotColor = healthy ? Theme.color(for: .online) : Color.orange

                    HStack(spacing: 8) {
                        Circle()
                            .fill(dotColor)
                            .frame(width: 7, height: 7)

                        VStack(alignment: .leading, spacing: 1) {
                            Text(model.model)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Text("\(model.host):\(model.port) · \(model.service)")
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        if !model.backend.isEmpty {
                            Text(model.backend)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: 5, style: .continuous)
                                        .fill(Color.primary.opacity(0.06))
                                )
                        }

                        Text(model.status.capitalized)
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(dotColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(dotColor.opacity(0.14))
                            )
                    }
                }
            }
        }
    }

    private var gatewayLanesCard: some View {
        SectionCard(
            title: "Gateway Lanes",
            subtitle: "\(remote.lanes.count) lanes",
            icon: "arrow.triangle.branch",
            accent: Color(red: 0.48, green: 0.42, blue: 0.96)
        ) {
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(remote.lanes) { lane in
                    let isHealthy = lane.healthy ?? true
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(spacing: 5) {
                            Circle()
                                .fill(isHealthy ? Theme.color(for: .online) : Theme.color(for: .offline))
                                .frame(width: 6, height: 6)
                            Text(lane.name)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            Spacer()
                            Text("\(lane.active)/\(lane.activeLimit)")
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                        }

                        if lane.activeLimit > 0 {
                            MetricBar(fraction: Double(lane.active) / Double(lane.activeLimit), height: 4)
                        }

                        if lane.queued > 0 || lane.queueLimit > 0 {
                            Text("Queue \(lane.queued)/\(lane.queueLimit)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(lane.queued > 0 ? Color.orange : Color.secondary)
                        }
                    }
                    .padding(8)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.035))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .strokeBorder(Color.primary.opacity(0.07), lineWidth: 0.75)
                    )
                }
            }
        }
    }

    private var topModelsAndSidecarsCard: some View {
        SectionCard(
            title: "24h Top Models & Sidecars",
            icon: "chart.bar.fill",
            accent: Theme.warmStart
        ) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(remote.usageByModel24h.prefix(6)) { row in
                    HStack(spacing: 8) {
                        Text(row.model)
                            .font(.caption.weight(.medium))
                            .lineLimit(1)
                        Spacer()
                        Text("\(row.requests) req")
                            .font(.caption2.monospacedDigit().weight(.medium))
                        Text("\(Formatters.tokens(row.promptTokens + row.completionTokens)) tok")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        if let avg = row.avgDurationSeconds {
                            Text(String(format: "%.1fs", avg))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                }

                if !remote.usageByModel24h.isEmpty && !remote.sidecarUsage24h.isEmpty {
                    Divider().opacity(0.35)
                }

                ForEach(remote.sidecarUsage24h.prefix(6)) { sidecar in
                    HStack(spacing: 8) {
                        Text(sidecar.service)
                            .font(.caption.weight(.medium))
                        Text(sidecar.category)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.06)))
                        Spacer()
                        Text("\(sidecar.requests) req")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var directNodesCard: some View {
        SectionCard(
            title: "Direct & Custom Nodes",
            subtitle: "\(remote.directNodes.filter { $0.health == .online }.count)/\(remote.directNodes.count) online",
            icon: "network",
            accent: Theme.coolStart
        ) {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(remote.directNodes) { node in
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            HealthBadge(health: node.health, compact: true)
                            Text(node.name)
                                .font(.caption.weight(.semibold))
                            Spacer()
                            if let latency = node.latencyMs {
                                Text(Formatters.latency(latency))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        HStack(spacing: 6) {
                            Text(node.baseURL)
                                .font(.caption2.monospaced())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                            Spacer()
                            if let detail = node.detail, !detail.isEmpty {
                                Text(detail)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        if node.kvCacheUsagePct != nil || node.requestsRunning != nil || !node.loadedModels.isEmpty {
                            HStack(spacing: 8) {
                                if let kv = node.kvCacheUsagePct {
                                    Text(String(format: "KV %.1f%%", kv))
                                        .font(.caption2.monospacedDigit().weight(.medium))
                                        .foregroundStyle(kv >= 85 ? Color.orange : Color.secondary)
                                }
                                if let running = node.requestsRunning {
                                    Text("run \(running)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                if let waiting = node.requestsWaiting, waiting > 0 {
                                    Text("wait \(waiting)")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.orange)
                                }
                                if !node.loadedModels.isEmpty {
                                    Text(node.loadedModels.prefix(2).joined(separator: ", "))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .padding(.leading, 14)
                        }
                    }

                    if node.id != remote.directNodes.last?.id {
                        Divider().opacity(0.35)
                    }
                }
            }
        }
    }

    private func kpiMini(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9.5))
            Text(text)
                .font(.caption2.monospacedDigit().weight(.medium))
        }
        .foregroundStyle(color)
    }

    private func kpiItem(label: String, value: String, valueColor: Color = .primary) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
                .foregroundStyle(valueColor)
                .lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
