import LLMMonitorCore
import SwiftUI

struct RemoteFleetSectionView: View {
    let remote: RemoteTelemetry
    let config: AppConfig

    @State private var expandedHostIDs: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if !config.enableRemoteFleet {
                SectionCard(title: "Remote Fleet") {
                    Text("Remote fleet monitoring is disabled in Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                fleetSummaryCard
                activeModelsCard
                gatewayLanesCard
                hostsAndGPUsCard
                topModelsAndSidecarsCard
                directNodesCard
            }
        }
    }

    private var fleetSummaryCard: some View {
        let vramTotal = max(remote.totalVRAMTotalMiB, 1)
        let vramFraction = remote.totalVRAMTotalMiB > 0 ? remote.totalVRAMUsedMiB / vramTotal : 0

        return SectionCard(
            title: "Fleet Overview",
            subtitle: remote.fleetMode.map { "Mode: \($0)" },
            trailing: AnyView(
                HStack(spacing: 6) {
                    if remote.alertsCount > 0 {
                        Text("\(remote.alertsCount) alerts")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.red)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule().fill(Color.red.opacity(0.14)))
                    }
                    Text("\(remote.totalGPUs) GPUs")
                        .font(.caption.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.primary)
                }
            )
        ) {
            if remote.totalGPUs > 0 {
                HStack {
                    Text("VRAM \(Formatters.mib(remote.totalVRAMUsedMiB)) / \(Formatters.mib(remote.totalVRAMTotalMiB))")
                        .font(.callout.monospacedDigit().weight(.medium))
                    Spacer()
                    Text(Formatters.percent(vramFraction * 100))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                MetricBar(fraction: vramFraction, height: 7)
            }

            HStack(spacing: 10) {
                kpiItem(
                    label: "Power",
                    value: remote.totalPowerCapW > 0
                        ? String(format: "%.0f / %.0fW", remote.totalPowerDrawW, remote.totalPowerCapW)
                        : String(format: "%.0fW", remote.totalPowerDrawW)
                )
                kpiItem(
                    label: "Max Temp",
                    value: remote.maxTempC > 0 ? String(format: "%.0f°C", remote.maxTempC) : "--",
                    valueColor: remote.maxTempC > 0 ? Theme.temperatureColor(remote.maxTempC) : .secondary
                )
                kpiItem(
                    label: "24h Req",
                    value: "\(remote.requests24h)"
                )
                kpiItem(
                    label: "Success",
                    value: remote.successRatePct.map { Formatters.percent($0, decimals: 1) } ?? "--"
                )
            }

            HStack(spacing: 10) {
                kpiItem(
                    label: "24h In",
                    value: Formatters.tokens(remote.inputTokens24h)
                )
                kpiItem(
                    label: "24h Out",
                    value: Formatters.tokens(remote.outputTokens24h)
                )
                kpiItem(
                    label: "7d Req",
                    value: "\(remote.requests7d)"
                )
                kpiItem(
                    label: "GW Cache",
                    value: remote.gatewayCachedRatioPct.map { Formatters.percent($0, decimals: 1) } ?? "--"
                )
            }
        }
    }

    private var activeModelsCard: some View {
        SectionCard(
            title: "Active Fleet Models",
            subtitle: "\(remote.activeModels.count)"
        ) {
            if remote.activeModels.isEmpty {
                Text("No active fleet models reported.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(remote.activeModels) { model in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(model.status.lowercased() == "online" || model.status.lowercased() == "running" ? Color.green : Color.orange)
                                .frame(width: 6, height: 6)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(model.model)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Text("\(model.host):\(model.port) · \(model.service)")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                            if !model.backend.isEmpty {
                                Text(model.backend)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 2)
                                    .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
                            }
                        }
                    }
                }
            }
        }
    }

    private var gatewayLanesCard: some View {
        SectionCard(
            title: "Gateway Lanes",
            subtitle: "\(remote.lanes.count)"
        ) {
            if remote.lanes.isEmpty {
                Text("No routing lanes reported.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 6) {
                    ForEach(remote.lanes) { lane in
                        let isHealthy = lane.healthy ?? true
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(isHealthy ? Color.green : Color.red)
                                    .frame(width: 6, height: 6)
                                Text(lane.name)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                Spacer()
                                Text("\(lane.active)/\(lane.activeLimit)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            if lane.queued > 0 || lane.queueLimit > 0 {
                                Text("Queue \(lane.queued)/\(lane.queueLimit)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(lane.queued > 0 ? Color.orange : Color.secondary)
                            }
                        }
                        .padding(6)
                        .background(
                            RoundedRectangle(cornerRadius: 6, style: .continuous)
                                .fill(Color.primary.opacity(0.04))
                        )
                    }
                }
            }
        }
    }

    private var hostsAndGPUsCard: some View {
        SectionCard(
            title: "Hosts & GPUs",
            subtitle: "\(remote.hosts.count) hosts"
        ) {
            if remote.hosts.isEmpty {
                Text("No host GPU nodes loaded yet.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(remote.hosts) { host in
                        let vramFraction = host.vramTotalMiB > 0 ? host.vramUsedMiB / host.vramTotalMiB : 0
                        let isExpanded = expandedHostIDs.contains(host.id)

                        VStack(alignment: .leading, spacing: 5) {
                            Button {
                                if isExpanded {
                                    expandedHostIDs.remove(host.id)
                                } else {
                                    expandedHostIDs.insert(host.id)
                                }
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(.secondary)
                                    Text(host.host)
                                        .font(.callout.weight(.semibold))
                                    Text("(\(host.gpuCount) GPUs)")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                    Text("\(Formatters.mib(host.vramUsedMiB))/\(Formatters.mib(host.vramTotalMiB))")
                                        .font(.caption2.monospacedDigit())
                                    if host.maxTempC > 0 {
                                        Text(String(format: "%.0f°C", host.maxTempC))
                                            .font(.caption2.monospacedDigit().weight(.medium))
                                            .foregroundStyle(Theme.temperatureColor(host.maxTempC))
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            MetricBar(fraction: vramFraction, height: 5)

                            if isExpanded && !host.devices.isEmpty {
                                VStack(alignment: .leading, spacing: 4) {
                                    ForEach(host.devices) { gpu in
                                        let gpuFrac = gpu.vramTotalMiB > 0 ? gpu.vramUsedMiB / gpu.vramTotalMiB : 0
                                        VStack(alignment: .leading, spacing: 2) {
                                            HStack(spacing: 6) {
                                                Text("GPU\(gpu.index)")
                                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                                    .foregroundStyle(.secondary)
                                                Text(shortGPUName(gpu.name))
                                                    .font(.caption2)
                                                    .lineLimit(1)
                                                Spacer()
                                                if let util = gpu.utilizationPct {
                                                    Text(Formatters.percent(util))
                                                        .font(.caption2.monospacedDigit())
                                                }
                                                if let power = gpu.powerDrawW {
                                                    Text(String(format: "%.0fW", power))
                                                        .font(.caption2.monospacedDigit())
                                                        .foregroundStyle(.secondary)
                                                }
                                                if let temp = gpu.tempC {
                                                    Text(String(format: "%.0f°C", temp))
                                                        .font(.caption2.monospacedDigit())
                                                        .foregroundStyle(Theme.temperatureColor(temp))
                                                }
                                            }
                                            HStack(spacing: 6) {
                                                MetricBar(fraction: gpuFrac, height: 4)
                                                Text("\(Formatters.mib(gpu.vramUsedMiB))/\(Formatters.mib(gpu.vramTotalMiB))")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.tertiary)
                                            }
                                            if !gpu.boundServices.isEmpty {
                                                Text(gpu.boundServices.joined(separator: ", "))
                                                    .font(.caption2)
                                                    .foregroundStyle(.tertiary)
                                                    .lineLimit(1)
                                            }
                                        }
                                        .padding(.leading, 12)
                                        .padding(.vertical, 2)
                                    }
                                }
                            }
                        }

                        if host.id != remote.hosts.last?.id {
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
    }

    private var topModelsAndSidecarsCard: some View {
        SectionCard(title: "24h Top Models & Sidecars") {
            if remote.usageByModel24h.isEmpty && remote.sidecarUsage24h.isEmpty {
                Text("No 24h fleet usage rows reported.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(remote.usageByModel24h.prefix(5)) { row in
                        HStack(spacing: 6) {
                            Text(row.model)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)
                            Spacer()
                            Text("\(row.requests) req")
                                .font(.caption2.monospacedDigit())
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
                        Divider().opacity(0.4)
                    }

                    ForEach(remote.sidecarUsage24h.prefix(6)) { sidecar in
                        HStack(spacing: 6) {
                            Text(sidecar.service)
                                .font(.caption.weight(.medium))
                            Text(sidecar.category)
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Spacer()
                            Text("\(sidecar.requests) req")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var directNodesCard: some View {
        SectionCard(
            title: "Direct & Custom Nodes",
            subtitle: "\(remote.directNodes.filter { $0.health == .online }.count)/\(remote.directNodes.count) online"
        ) {
            if remote.directNodes.isEmpty {
                Text("No direct nodes probed.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(remote.directNodes) { node in
                        VStack(alignment: .leading, spacing: 2) {
                            HStack(spacing: 6) {
                                HealthBadge(health: node.health, compact: true)
                                Text(node.name)
                                    .font(.caption.weight(.medium))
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
                                            .font(.caption2.monospacedDigit())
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
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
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

    private func shortGPUName(_ raw: String) -> String {
        raw
            .replacingOccurrences(of: "NVIDIA GeForce ", with: "")
            .replacingOccurrences(of: "NVIDIA ", with: "")
    }
}
