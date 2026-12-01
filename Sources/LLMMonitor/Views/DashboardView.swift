import LLMMonitorCore
import SwiftUI

struct DashboardView: View {
    @Bindable var viewModel: MonitorViewModel
    let onOpenSettings: () -> Void
    let onQuit: () -> Void

    @State private var showSourcesDetails: Bool = false

    private var snapshot: TelemetrySnapshot { viewModel.snapshot }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            Divider().opacity(0.5)
            tabPickerBar
            sourcesStrip
            Divider().opacity(0.4)

            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    switch viewModel.selectedTab {
                    case .overview:
                        overviewContent
                    case .local:
                        LocalSectionView(local: snapshot.local, config: viewModel.config)
                    case .remote:
                        RemoteFleetSectionView(remote: snapshot.remote, config: viewModel.config)
                    case .cloud:
                        CloudUsageSectionView(cloud: snapshot.cloud, config: viewModel.config)
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 440, height: 560)
    }

    private var headerBar: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("LLMMonitor")
                        .font(.headline.weight(.semibold))
                    HealthBadge(health: snapshot.overallHealth)
                }
                Text("Updated \(Formatters.relativeTime(viewModel.lastUpdated))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            Button {
                Task { await viewModel.refreshNow() }
            } label: {
                if viewModel.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.75)
                        .frame(width: 16, height: 16)
                } else {
                    Image(systemName: "arrow.clockwise")
                }
            }
            .buttonStyle(.borderless)
            .help("Refresh Now")

            Button {
                viewModel.toggleFloatingWidget()
            } label: {
                Image(systemName: viewModel.isFloatingWidgetVisible ? "pip.fill" : "pip")
                    .foregroundStyle(viewModel.isFloatingWidgetVisible ? Color.accentColor : Color.secondary)
            }
            .buttonStyle(.borderless)
            .help(viewModel.isFloatingWidgetVisible ? "Hide Floating Widget" : "Show Floating Widget")

            Button(action: onOpenSettings) {
                Image(systemName: "gearshape")
            }
            .buttonStyle(.borderless)
            .help("Settings")

            Menu {
                Button("Refresh Now") {
                    Task { await viewModel.refreshNow() }
                }
                Button(viewModel.isFloatingWidgetVisible ? "Hide Floating Widget" : "Show Floating Widget") {
                    viewModel.toggleFloatingWidget()
                }
                Button("Settings...") {
                    onOpenSettings()
                }
                Divider()
                Button("Quit LLMMonitor", role: .destructive) {
                    onQuit()
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("More Actions")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
    }

    private var tabPickerBar: some View {
        Picker("Scope", selection: $viewModel.selectedTab) {
            ForEach(DashboardTab.allCases, id: \.self) { tab in
                Text(Formatters.tabTitle(tab)).tag(tab)
            }
        }
        .pickerStyle(.segmented)
        .labelsHidden()
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private var sourcesStrip: some View {
        let onlineCount = snapshot.sources.filter { $0.health == .online }.count
        let degradedCount = snapshot.sources.filter { $0.health == .degraded }.count
        let offlineCount = snapshot.sources.filter { $0.health == .offline }.count

        return VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeInOut(duration: 0.15)) {
                    showSourcesDetails.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    Text("Sources")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                    sourcePill(count: onlineCount, label: "online", color: .green)
                    if degradedCount > 0 {
                        sourcePill(count: degradedCount, label: "degraded", color: .orange)
                    }
                    if offlineCount > 0 {
                        sourcePill(count: offlineCount, label: "offline", color: .red)
                    }
                    Spacer()
                    Image(systemName: showSourcesDetails ? "chevron.up" : "chevron.down")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showSourcesDetails {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(snapshot.sources) { source in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Theme.color(for: source.health))
                                    .frame(width: 6, height: 6)
                                Text(source.name)
                                    .font(.caption2)
                                if let latency = source.latencyMs {
                                    Text(Formatters.latency(latency))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.horizontal, 7)
                            .padding(.vertical, 3)
                            .background(
                                RoundedRectangle(cornerRadius: 6, style: .continuous)
                                    .fill(Color.primary.opacity(0.05))
                            )
                            .help(source.message ?? Theme.label(for: source.health))
                        }
                    }
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 7)
    }

    private func sourcePill(count: Int, label: String, color: Color) -> some View {
        HStack(spacing: 4) {
            Circle()
                .fill(color)
                .frame(width: 6, height: 6)
            Text("\(count) \(label)")
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private var overviewContent: some View {
        VStack(alignment: .leading, spacing: 10) {
            // Local Summary Card
            SectionCard(
                title: "Local Apple Silicon",
                subtitle: snapshot.local.gpu.name,
                trailing: AnyView(
                    Button("Details") {
                        viewModel.selectedTab = .local
                    }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.borderless)
                )
            ) {
                let gpu = snapshot.local.gpu
                if gpu.available {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("GPU Utilization")
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            Text(Formatters.percent(gpu.deviceUtilizationPct))
                                .font(.title3.monospacedDigit().weight(.semibold))
                                .foregroundStyle(Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0))
                        }
                        GPUSparklineView(
                            samples: snapshot.local.utilizationHistory,
                            tint: Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0),
                            height: 28
                        )
                    }
                    HStack(spacing: 10) {
                        Text("RAM \(Formatters.bytes(gpu.unifiedMemoryUsedBytes)) / \(Formatters.bytes(gpu.unifiedMemoryTotalBytes))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                        Spacer()
                        Text("\(snapshot.local.runtimes.filter { $0.health == .online }.count) local runtimes online")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                } else {
                    Text("Local GPU metrics unavailable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Remote Fleet Summary Card
            SectionCard(
                title: "Remote GPU Fleet",
                subtitle: "\(snapshot.remote.totalGPUs) GPUs · \(snapshot.remote.hosts.count) hosts",
                trailing: AnyView(
                    Button("Details") {
                        viewModel.selectedTab = .remote
                    }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.borderless)
                )
            ) {
                let remote = snapshot.remote
                if remote.totalGPUs > 0 {
                    let frac = remote.totalVRAMTotalMiB > 0 ? remote.totalVRAMUsedMiB / remote.totalVRAMTotalMiB : 0
                    HStack {
                        Text("VRAM \(Formatters.mib(remote.totalVRAMUsedMiB)) / \(Formatters.mib(remote.totalVRAMTotalMiB))")
                            .font(.caption.monospacedDigit().weight(.medium))
                        Spacer()
                        Text("\(Int(remote.totalPowerDrawW.rounded()))W · \(Int(remote.maxTempC.rounded()))°C")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    MetricBar(fraction: frac, height: 6)

                    if !remote.activeModels.isEmpty {
                        VStack(alignment: .leading, spacing: 3) {
                            ForEach(remote.activeModels.prefix(3)) { model in
                                HStack {
                                    Text(model.model)
                                        .font(.caption2.weight(.medium))
                                        .lineLimit(1)
                                    Spacer()
                                    Text("\(model.host):\(model.port)")
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                } else {
                    Text("Fleet dashboard offline or unconfigured")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            // Cloud Summary Card
            SectionCard(
                title: "Cloud APIs & Quotas",
                subtitle: "24h Cloud-Only",
                trailing: AnyView(
                    Button("Details") {
                        viewModel.selectedTab = .cloud
                    }
                    .font(.caption2.weight(.medium))
                    .buttonStyle(.borderless)
                )
            ) {
                let cloud = snapshot.cloud
                HStack(spacing: 10) {
                    overviewStat(label: "Requests", value: "\(cloud.totalRequests24h)")
                    overviewStat(label: "Tokens", value: Formatters.tokens(cloud.totalInputTokens24h + cloud.totalOutputTokens24h))
                    overviewStat(label: "24h Cost", value: Formatters.currency(cloud.totalEstimatedCostUSD24h))
                    overviewStat(label: "7d Cost", value: Formatters.currency(cloud.totalEstimatedCostUSD7d))
                }

                let topQuotas = cloud.providers
                    .flatMap(\.quotas)
                    .filter { $0.usedFraction != nil }
                    .sorted { ($0.usedFraction ?? 0) > ($1.usedFraction ?? 0) }
                    .prefix(3)

                if !topQuotas.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(topQuotas)) { quota in
                            let used = quota.usedFraction ?? 0
                            let color = Theme.color(for: quota.status, usedFraction: quota.usedFraction)
                            HStack(spacing: 6) {
                                Text("\(quota.provider) · \(quota.label)")
                                    .font(.caption2)
                                    .lineLimit(1)
                                Spacer()
                                MetricBar(fraction: used, tint: color, height: 4)
                                    .frame(width: 70)
                                Text(Formatters.percent(used * 100))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(color)
                                    .frame(width: 34, alignment: .trailing)
                            }
                        }
                    }
                }
            }
        }
    }

    private func overviewStat(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.semibold))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}
