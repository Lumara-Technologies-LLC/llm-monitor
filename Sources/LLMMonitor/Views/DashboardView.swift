import AppKit
import LLMMonitorCore
import SwiftUI

struct DashboardView: View {
    @Bindable var viewModel: MonitorViewModel
    let onOpenSettings: () -> Void
    let onQuit: () -> Void
    var onPopOut: (() -> Void)? = nil
    var isPopOutWindow: Bool = false

    @State private var showSourcesDetails: Bool = false
    @State private var copiedRouteID: String? = nil
    @State private var copyResetTask: Task<Void, Never>? = nil
    @Namespace private var tabGlassNamespace

    private var snapshot: TelemetrySnapshot { viewModel.snapshot }

    private var openAIApps: [LocalProcessInfo] {
        snapshot.local.runningProcesses.filter { $0.category.lowercased() == "agent" }
    }

    private var onlineLocalRuntimes: [LocalRuntimeStatus] {
        snapshot.local.runtimes.filter { $0.health == .online }
    }

    private var activeQuotaCount: Int {
        snapshot.cloud.providers.reduce(0) { $0 + $1.quotas.count }
    }

    private var hasConfiguredRemote: Bool {
        !viewModel.config.fleetDashboardURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || viewModel.config.customEndpoints.contains(where: \.enabled)
    }

    private var remoteDiagnosticMessage: String? {
        let remoteIssues = snapshot.sources.filter {
            $0.scope == .remote && ($0.health == .offline || $0.health == .degraded)
        }
        return remoteIssues.compactMap(\.message).first(where: { !$0.isEmpty })
            ?? remoteIssues.first.map { "\($0.name): \(Theme.label(for: $0.health))" }
    }

    var body: some View {
        VStack(spacing: 0) {
            headerBar
            if showSourcesDetails {
                sourcesDetailStrip
                    .transition(.opacity.combined(with: .move(edge: .top)))
            }
            Divider().opacity(0.4)
            tabPillBar
            Divider().opacity(0.35)

            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    switch viewModel.selectedTab {
                    case .overview:
                        overviewContent
                    case .local:
                        LocalSectionView(local: snapshot.local, config: viewModel.config)
                    case .remote:
                        RemoteFleetSectionView(
                            remote: snapshot.remote,
                            config: viewModel.config,
                            sources: snapshot.sources,
                            onOpenSettings: onOpenSettings,
                            onRefresh: {
                                Task { await viewModel.refreshNow() }
                            }
                        )
                    case .cloud:
                        CloudUsageSectionView(cloud: snapshot.cloud, config: viewModel.config)
                    }
                }
                .padding(15)
            }
        }
        .frame(
            minWidth: isPopOutWindow ? 560 : 540,
            idealWidth: isPopOutWindow ? 760 : 540,
            maxWidth: isPopOutWindow ? .infinity : 540,
            minHeight: isPopOutWindow ? 640 : 660,
            idealHeight: isPopOutWindow ? 720 : 660,
            maxHeight: isPopOutWindow ? .infinity : 660
        )
    }

    private var headerBar: some View {
        let status = Theme.friendlyStatus(for: snapshot)
        let configuredSources = snapshot.sources.filter { $0.health != .unconfigured }
        let configuredCount = configuredSources.count
        let onlineCount = configuredSources.filter { $0.health == .online }.count

        return HStack(spacing: 10) {
            // App icon badge
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Theme.coolStart, Theme.coolEnd],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                Image(systemName: "cpu.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
            }
            .frame(width: 30, height: 30)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 7) {
                    Text("LLMMonitor")
                        .font(.headline.weight(.bold))

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showSourcesDetails.toggle()
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: status.icon)
                                .font(.system(size: 9, weight: .semibold))
                            Text(
                                configuredCount > 0 && onlineCount < configuredCount
                                    ? "\(status.label) · \(onlineCount)/\(configuredCount)"
                                    : status.label
                            )
                                .font(.caption2.weight(.semibold))
                                .monospacedDigit()
                            Image(systemName: showSourcesDetails ? "chevron.up" : "chevron.down")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(status.color)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .liquidGlassCapsule(tint: status.color.opacity(0.16), interactive: true)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Toggle collector signals & latency details")
                }

                Text("Updated \(Formatters.relativeTime(viewModel.lastUpdated))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Spacer()

            headerActionCluster
        }
        .padding(.horizontal, 14)
        .padding(.top, isPopOutWindow ? 28 : 11)
        .padding(.bottom, 10)
    }

    @ViewBuilder
    private var headerActionCluster: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 6) {
                headerActionButtons
            }
        } else {
            headerActionButtons
        }
    }

    private var headerActionButtons: some View {
        HStack(spacing: 5) {
            headerIconButton(help: "Refresh Now") {
                Task { await viewModel.refreshNow() }
            } label: {
                if viewModel.isRefreshing {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.7)
                        .frame(width: 14, height: 14)
                } else {
                    Image(systemName: "arrow.clockwise")
                        .font(.system(size: 12, weight: .medium))
                }
            }

            headerIconButton(
                help: viewModel.isFloatingWidgetVisible ? "Hide Floating HUD" : "Show Floating HUD",
                isActive: viewModel.isFloatingWidgetVisible
            ) {
                viewModel.toggleFloatingWidget()
            } label: {
                Image(systemName: viewModel.isFloatingWidgetVisible ? "pip.fill" : "pip")
                    .font(.system(size: 12, weight: .medium))
            }

            headerIconButton(help: "Settings") {
                onOpenSettings()
            } label: {
                Image(systemName: "gearshape")
                    .font(.system(size: 12, weight: .medium))
            }

            Menu {
                if let onPopOut {
                    Button("Open Dashboard Window") {
                        onPopOut()
                    }
                }
                Button(
                    viewModel.config.floatingWidgetClickThrough
                        ? "Disable HUD Click-Through"
                        : "Enable HUD Click-Through"
                ) {
                    viewModel.setFloatingWidgetClickThrough(!viewModel.config.floatingWidgetClickThrough)
                }
                Divider()
                Button("Quit LLMMonitor", role: .destructive) {
                    onQuit()
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .frame(width: 28, height: 28)
                    .liquidGlassControl(in: Circle(), interactive: true)
                    .contentShape(Circle())
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("More Actions")
        }
    }

    @ViewBuilder
    private func headerIconButton<Label: View>(
        help: String,
        isActive: Bool = false,
        action: @escaping () -> Void,
        @ViewBuilder label: () -> Label
    ) -> some View {
        Button(action: action) {
            label()
                .foregroundStyle(isActive ? Theme.coolStart : .secondary)
                .frame(width: 28, height: 28)
                .liquidGlassControl(
                    in: Circle(),
                    tint: isActive ? Theme.coolStart.opacity(0.24) : nil,
                    interactive: true
                )
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    @ViewBuilder
    private var tabPillBar: some View {
        if #available(macOS 26.0, *) {
            GlassEffectContainer(spacing: 4) {
                HStack(spacing: 4) {
                    ForEach(DashboardTab.allCases, id: \.self) { tab in
                        let isSelected = viewModel.selectedTab == tab
                        let badge = tabBadge(for: tab)

                        Button {
                            withAnimation(.spring(duration: 0.28, bounce: 0.16)) {
                                viewModel.selectedTab = tab
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: tabIcon(for: tab))
                                    .font(.system(size: 10.5, weight: .semibold))
                                Text(Formatters.tabTitle(tab))
                                    .font(.caption.weight(isSelected ? .semibold : .medium))
                                    .lineLimit(1)
                                if let badge {
                                    Text(badge)
                                        .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                        .monospacedDigit()
                                        .foregroundStyle(isSelected ? Theme.coolStart : Color.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(
                                            Capsule(style: .continuous)
                                                .fill(isSelected ? Theme.coolStart.opacity(0.16) : Color.primary.opacity(0.08))
                                        )
                                }
                            }
                            .foregroundStyle(isSelected ? Color.primary : Color.secondary)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity)
                            .background {
                                if isSelected {
                                    Capsule(style: .continuous)
                                        .fill(Color.clear)
                                        .glassEffect(.regular.tint(Theme.coolStart.opacity(0.18)).interactive(), in: Capsule())
                                        .glassEffectID("activeTab", in: tabGlassNamespace)
                                }
                            }
                            .contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(4)
                .glassEffect(.regular, in: Capsule())
            }
            .padding(.horizontal, 14)
            .padding(.top, 9)
            .padding(.bottom, 6)
        } else {
            HStack(spacing: 5) {
                ForEach(DashboardTab.allCases, id: \.self) { tab in
                    let isSelected = viewModel.selectedTab == tab
                    let badge = tabBadge(for: tab)

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            viewModel.selectedTab = tab
                        }
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: tabIcon(for: tab))
                                .font(.system(size: 10.5, weight: .semibold))
                            Text(Formatters.tabTitle(tab))
                                .font(.caption.weight(isSelected ? .semibold : .medium))
                                .lineLimit(1)
                            if let badge {
                                Text(badge)
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(isSelected ? Color.white : Color.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(isSelected ? Color.white.opacity(0.24) : Color.primary.opacity(0.08))
                                    )
                            }
                        }
                        .foregroundStyle(isSelected ? Color.white : Color.secondary)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(
                                    isSelected
                                        ? LinearGradient(
                                            colors: [Theme.coolStart, Theme.coolEnd],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                        : LinearGradient(
                                            colors: [Color.clear, Color.clear],
                                            startPoint: .leading,
                                            endPoint: .trailing
                                        )
                                )
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(Color.primary.opacity(0.055))
            )
            .padding(.horizontal, 14)
            .padding(.top, 9)
            .padding(.bottom, 6)
        }
    }

    private func tabIcon(for tab: DashboardTab) -> String {
        switch tab {
        case .overview: return "square.grid.2x2.fill"
        case .local: return "desktopcomputer"
        case .remote: return "server.rack"
        case .cloud: return "gauge.with.dots.needle.67percent"
        }
    }

    private func tabBadge(for tab: DashboardTab) -> String? {
        switch tab {
        case .overview:
            return nil
        case .local:
            return openAIApps.isEmpty ? nil : "\(openAIApps.count)"
        case .remote:
            return snapshot.remote.totalGPUs > 0 ? "\(snapshot.remote.totalGPUs)" : nil
        case .cloud:
            return activeQuotaCount > 0 ? "\(activeQuotaCount)" : nil
        }
    }

    private var sourcesDetailStrip: some View {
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
            .padding(.horizontal, 14)
        }
        .padding(.bottom, 8)
    }

    // MARK: - Overview Tab

    private var overviewContent: some View {
        VStack(alignment: .leading, spacing: 11) {
            // Best Route Now banner
            bestRouteBanner

            // Top 2-column hero grid
            HStack(alignment: .top, spacing: 10) {
                thisMacHeroCard
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                gpuFleetHeroCard
                    .frame(maxWidth: .infinity, alignment: .topLeading)
            }

            // Open AI Apps & Local Runtimes strip
            openAppsAndRuntimesCard

            // Model Limits & Quotas overview card
            modelLimitsOverviewCard
        }
    }

    private var bestRouteBanner: some View {
        let summary = viewModel.routeSummary
        let best = summary.best
        let accent: Color = best.map { $0.isTight ? Theme.warmEnd : Theme.coolEnd } ?? .secondary
        let runnerUp = summary.runnersUp.first
        let hasSavings = summary.estimatedLocalFleetSavingsUSD24h >= 0.05

        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(accent)
                    .frame(width: 18)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("Best")
                            .font(.system(size: 9.5, weight: .bold))
                            .textCase(.uppercase)
                            .foregroundStyle(accent)

                        if let best {
                            Text(best.title)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)

                            Text(best.detail)
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(accent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(accent.opacity(0.13))
                                )
                                .lineLimit(1)
                        } else {
                            Text(summary.headline)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }

                    if runnerUp != nil || hasSavings {
                        HStack(spacing: 6) {
                            if let runnerUp {
                                Text("Next: \(runnerUp.title)")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .help("\(runnerUp.title) · \(runnerUp.detail)")
                            }

                            if runnerUp != nil && hasSavings {
                                Text("·")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }

                            if hasSavings {
                                Text("Est. \(Formatters.currency(summary.estimatedLocalFleetSavingsUSD24h)) saved/24h")
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(Theme.coolEnd)
                                    .lineLimit(1)
                                    .help("Estimated 24h cloud cost avoided by local and GPU fleet tokens")
                            }
                        }
                    }
                }

                Spacer(minLength: 4)

                if let best {
                    let isCopied = copiedRouteID == best.id
                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(best.copyValue, forType: .string)
                        copiedRouteID = best.id
                        copyResetTask?.cancel()
                        copyResetTask = Task {
                            try? await Task.sleep(for: .seconds(1.5))
                            guard !Task.isCancelled else { return }
                            copiedRouteID = nil
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: isCopied ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 9.5, weight: .semibold))
                            Text(isCopied ? "Copied" : "Copy")
                                .font(.caption2.weight(.semibold))
                        }
                        .foregroundStyle(isCopied ? Theme.coolEnd : .primary)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(isCopied ? Theme.coolEnd.opacity(0.16) : Color.primary.opacity(0.08))
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Copy \(best.copyValue)")
                }
            }
        }
        .padding(.horizontal, 11)
        .padding(.vertical, 9)
        .liquidGlassSurface(cornerRadius: Theme.cornerRadius)
    }

    private var thisMacHeroCard: some View {
        let gpu = snapshot.local.gpu
        let memTotal = max(gpu.unifiedMemoryTotalBytes, 1)
        let memFrac = gpu.unifiedMemoryTotalBytes > 0 ? Double(gpu.unifiedMemoryUsedBytes) / Double(memTotal) : 0

        return Button {
            viewModel.selectedTab = .local
        } label: {
            SectionCard(
                title: "This Mac",
                subtitle: gpu.name,
                icon: "desktopcomputer",
                accent: Theme.coolStart,
                trailing: AnyView(
                    Image(systemName: "chevron.right")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                )
            ) {
                if gpu.available {
                    HStack(alignment: .center, spacing: 10) {
                        RadialGaugeView(
                            fraction: gpu.deviceUtilizationPct / 100.0,
                            valueText: Formatters.percent(gpu.deviceUtilizationPct),
                            label: "GPU",
                            size: 68,
                            lineWidth: 6
                        )

                        VStack(alignment: .leading, spacing: 5) {
                            GPUSparklineView(
                                samples: snapshot.local.utilizationHistory,
                                tint: Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0),
                                height: 34
                            )

                            HStack(spacing: 4) {
                                microPill(
                                    icon: "thermometer.medium",
                                    text: gpu.thermalState.rawValue.capitalized,
                                    color: Theme.color(for: gpu.thermalState)
                                )
                                microPill(
                                    icon: "gauge.medium",
                                    text: gpu.memoryPressure.rawValue.capitalized,
                                    color: Theme.color(for: gpu.memoryPressure)
                                )
                            }
                        }
                    }

                    VStack(alignment: .leading, spacing: 3) {
                        HStack {
                            Text("Unified RAM")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Text("\(Formatters.bytes(gpu.unifiedMemoryUsedBytes)) / \(Formatters.bytes(gpu.unifiedMemoryTotalBytes))")
                                .font(.caption2.monospacedDigit().weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                        MetricBar(fraction: memFrac, height: 5)
                    }
                } else {
                    Text("Local GPU metrics unavailable")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(minHeight: 84, alignment: .center)
                }
            }
            .contentShape(RoundedRectangle(cornerRadius: Theme.cornerRadius, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var gpuFleetHeroCard: some View {
        let remote = snapshot.remote
        let vramFrac = remote.totalVRAMTotalMiB > 0 ? remote.totalVRAMUsedMiB / remote.totalVRAMTotalMiB : 0
        let allDevices = remote.hosts.flatMap(\.devices)

        return SectionCard(
            title: "GPU Fleet",
            subtitle: remote.totalGPUs > 0
                ? "\(remote.hosts.count) host\(remote.hosts.count == 1 ? "" : "s") · \(remote.activeModels.count) models"
                : (hasConfiguredRemote ? "Offline" : "Not connected"),
            icon: "server.rack",
            accent: Color(red: 0.46, green: 0.76, blue: 0.18),
            trailing: AnyView(
                Group {
                    if remote.totalGPUs > 0 {
                        Button {
                            viewModel.selectedTab = .remote
                        } label: {
                            HStack(spacing: 3) {
                                Text("\(remote.totalGPUs) GPUs")
                                    .font(.caption2.monospacedDigit().weight(.bold))
                                    .foregroundStyle(Theme.coolStart)
                                Image(systemName: "chevron.right")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.tertiary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
            )
        ) {
            if remote.totalGPUs > 0 {
                Button {
                    viewModel.selectedTab = .remote
                } label: {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .center, spacing: 10) {
                            RadialGaugeView(
                                fraction: vramFrac,
                                valueText: Formatters.percent(vramFrac * 100),
                                label: "VRAM",
                                size: 68,
                                lineWidth: 6
                            )

                            VStack(alignment: .leading, spacing: 5) {
                                Text("\(Formatters.mib(remote.totalVRAMUsedMiB)) / \(Formatters.mib(remote.totalVRAMTotalMiB))")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .lineLimit(1)

                                FlowLayout(spacing: 4) {
                                    microPill(
                                        icon: "bolt.fill",
                                        text: "\(Int(remote.totalPowerDrawW.rounded()))W",
                                        color: .secondary
                                    )
                                    if remote.maxTempC > 0 {
                                        microPill(
                                            icon: "thermometer.medium",
                                            text: "\(Int(remote.maxTempC.rounded()))°C",
                                            color: Theme.temperatureColor(remote.maxTempC)
                                        )
                                    }
                                    if remote.totalPowerDrawW > 0 && viewModel.config.electricityRateCentsPerKWh > 0 {
                                        let powerCost = PowerCostCalculator.estimate(
                                            watts: remote.totalPowerDrawW,
                                            centsPerKWh: viewModel.config.electricityRateCentsPerKWh
                                        )
                                        microPill(
                                            icon: "dollarsign.circle.fill",
                                            text: PowerCostCalculator.formatHourly(powerCost.usdPerHour),
                                            color: Theme.coolEnd
                                        )
                                        .help("\(PowerCostCalculator.formatDaily(powerCost.usdPerDay)) · \(PowerCostCalculator.formatMonthly(powerCost.usdPerMonth)) @ \(String(format: "%.2f", viewModel.config.electricityRateCentsPerKWh))¢/kWh")
                                    }
                                }
                            }
                        }

                        // Mini GPU heat/util bar strip: one tiny colored bar per GPU across all hosts
                        if !allDevices.isEmpty {
                            VStack(alignment: .leading, spacing: 3) {
                                HStack {
                                    Text("Per-GPU Load")
                                        .font(.system(size: 9.5, weight: .medium))
                                        .foregroundStyle(.tertiary)
                                    Spacer()
                                    Text("\(allDevices.count) cards")
                                        .font(.system(size: 9.5).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                miniGPUStrip(devices: allDevices)
                            }
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            } else if !hasConfiguredRemote {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Connect a Fleet Dashboard, DCGM GPU exporter, or vLLM node to track remote GPUs live.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    Button {
                        onOpenSettings()
                    } label: {
                        Label("Configure Fleet", systemImage: "slider.horizontal.3")
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .frame(minHeight: 88, alignment: .center)
            } else {
                VStack(alignment: .leading, spacing: 7) {
                    Text(remoteDiagnosticMessage ?? "Configured remote endpoints did not respond.")
                        .font(.caption2)
                        .foregroundStyle(.orange)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 6) {
                        Button {
                            Task { await viewModel.refreshNow() }
                        } label: {
                            Label("Retry", systemImage: "arrow.clockwise")
                                .font(.caption2.weight(.medium))
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            onOpenSettings()
                        } label: {
                            Text("Settings")
                                .font(.caption2.weight(.medium))
                        }
                        .controlSize(.small)
                    }
                }
                .frame(minHeight: 88, alignment: .center)
            }
        }
    }

    private func miniGPUStrip(devices: [RemoteGPUDevice]) -> some View {
        HStack(spacing: 3) {
            ForEach(devices) { gpu in
                let vramFrac = gpu.vramTotalMiB > 0 ? min(max(gpu.vramUsedMiB / gpu.vramTotalMiB, 0), 1) : 0
                let utilFrac = gpu.utilizationPct.map { min(max($0 / 100.0, 0), 1) } ?? vramFrac
                let loadFrac = max(utilFrac, vramFrac)
                let fillFraction = max(0.18, loadFrac)
                let barColor = gpu.tempC.map { $0 >= 78 ? Theme.temperatureColor($0) : Theme.utilizationColor(loadFrac) }
                    ?? Theme.utilizationColor(loadFrac)

                GeometryReader { proxy in
                    ZStack(alignment: .bottom) {
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(Color.primary.opacity(0.09))
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(barColor)
                            .frame(height: max(4, proxy.size.height * fillFraction))
                    }
                }
                .frame(height: 18)
                .help(gpuTooltip(gpu))
            }
        }
    }

    private func gpuTooltip(_ gpu: RemoteGPUDevice) -> String {
        var parts = ["\(gpu.host) GPU \(gpu.index) (\(Formatters.shortGPUName(gpu.name)))"]
        if let util = gpu.utilizationPct {
            parts.append("Util \(Formatters.percent(util))")
        }
        parts.append("VRAM \(Formatters.mib(gpu.vramUsedMiB))/\(Formatters.mib(gpu.vramTotalMiB))")
        if let temp = gpu.tempC {
            parts.append(String(format: "%.0f°C", temp))
        }
        return parts.joined(separator: " · ")
    }

    private var openAppsAndRuntimesCard: some View {
        let serverProcesses = snapshot.local.runningProcesses.filter { $0.category.lowercased() != "agent" }
        let totalActive = openAIApps.count + onlineLocalRuntimes.count + serverProcesses.count

        return SectionCard(
            title: "Active on This Mac",
            subtitle: totalActive > 0 ? "\(totalActive) running" : "Idle",
            icon: "app.badge.checkmark.fill",
            accent: Theme.coolEnd,
            trailing: AnyView(
                Button {
                    viewModel.selectedTab = .local
                } label: {
                    HStack(spacing: 3) {
                        Text("Local")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            )
        ) {
            if totalActive == 0 {
                Text("No local AI apps or inference servers detected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                FlowLayout(spacing: 6) {
                    ForEach(openAIApps) { app in
                        HStack(spacing: 5) {
                            Circle()
                                .fill(Theme.color(for: .online))
                                .frame(width: 6, height: 6)
                            Text(app.name)
                                .font(.caption2.weight(.semibold))
                                .lineLimit(1)
                            if app.instanceCount > 1 {
                                Text("×\(app.instanceCount)")
                                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                                    .monospacedDigit()
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Theme.color(for: .online).opacity(0.10))
                        )
                        .help("PID \(app.id): \(app.command)")
                    }

                    ForEach(onlineLocalRuntimes) { runtime in
                        let loadedCount = runtime.loadedModels.filter(\.isLoaded).count
                        HStack(spacing: 5) {
                            Image(systemName: "server.rack")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(Theme.coolStart)
                            Text(runtime.name)
                                .font(.caption2.weight(.semibold))
                            if loadedCount > 0 {
                                Text("\(loadedCount)M")
                                    .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(Theme.coolStart)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Theme.coolStart.opacity(0.11))
                        )
                        .help(runtime.endpoint)
                    }

                    ForEach(serverProcesses) { proc in
                        HStack(spacing: 5) {
                            Image(systemName: "terminal.fill")
                                .font(.system(size: 9, weight: .semibold))
                                .foregroundStyle(.secondary)
                            Text(proc.name)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)
                            if proc.instanceCount > 1 {
                                Text("×\(proc.instanceCount)")
                                    .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.06))
                        )
                        .help("PID \(proc.id): \(proc.command)")
                    }
                }
            }
        }
    }

    private var modelLimitsOverviewCard: some View {
        let providersWithQuotas = snapshot.cloud.providers.filter { !$0.quotas.isEmpty }
        let cloud = snapshot.cloud
        let totalTokens = cloud.totalInputTokens24h + cloud.totalOutputTokens24h

        return SectionCard(
            title: "Model Quotas",
            subtitle: "24h: \(Formatters.tokens(totalTokens)) tok · \(Formatters.currency(cloud.totalEstimatedCostUSD24h))",
            icon: "gauge.with.dots.needle.67percent",
            accent: Color(red: 0.48, green: 0.42, blue: 0.96),
            trailing: AnyView(
                Button {
                    viewModel.selectedTab = .cloud
                } label: {
                    HStack(spacing: 3) {
                        Text("All")
                        Image(systemName: "chevron.right")
                            .font(.system(size: 8.5, weight: .semibold))
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            )
        ) {
            if providersWithQuotas.isEmpty {
                HStack {
                    Text("No active quota windows reported yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Text("7d: \(Formatters.currency(cloud.totalEstimatedCostUSD7d))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            } else {
                VStack(alignment: .leading, spacing: 9) {
                    ForEach(providersWithQuotas) { provider in
                        if let primaryQuota = tightestQuota(for: provider) {
                            providerOverviewQuotaRow(
                                provider: provider,
                                primaryQuota: primaryQuota,
                                extraCount: max(0, provider.quotas.count - 1)
                            )
                        }
                    }
                }
            }
        }
    }

    private func tightestQuota(for provider: CloudProviderSummary) -> CloudQuotaWindow? {
        provider.quotas.max { lhs, rhs in
            let lScore = lhs.status == .exhausted ? 2.0 : (lhs.usedFraction ?? -1.0)
            let rScore = rhs.status == .exhausted ? 2.0 : (rhs.usedFraction ?? -1.0)
            return lScore < rScore
        }
    }

    private func providerOverviewQuotaRow(
        provider: CloudProviderSummary,
        primaryQuota: CloudQuotaWindow,
        extraCount: Int
    ) -> some View {
        let statusColor = Theme.color(for: primaryQuota.status, usedFraction: primaryQuota.usedFraction)
        let remainingLabel = Formatters.remainingText(status: primaryQuota.status, usedFraction: primaryQuota.usedFraction)
        let barFrac = primaryQuota.status == .exhausted ? 1.0 : (primaryQuota.usedFraction ?? 0)
        let pace = QuotaPaceAnalyzer.analyze(primaryQuota)
        let winBadge = Formatters.quotaWindowBadge(for: primaryQuota)
        let displayName = provider.displayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? Formatters.providerDisplayName(provider.id)
            : provider.displayName

        return Button {
            viewModel.selectedTab = .cloud
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 7) {
                    VendorBadgeView(providerID: provider.id, size: 20)

                    VStack(alignment: .leading, spacing: 1) {
                        HStack(spacing: 5) {
                            Text(displayName)
                                .font(.caption.weight(.semibold))
                                .lineLimit(1)
                            if extraCount > 0 {
                                Text("+\(extraCount)")
                                    .font(.system(size: 9, weight: .semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(Capsule(style: .continuous).fill(Color.primary.opacity(0.07)))
                            }
                        }

                        HStack(spacing: 5) {
                            Text("\(winBadge.shortCode) \(winBadge.fullLabel)")
                                .font(.system(size: 9, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(winBadge.color)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(winBadge.color.opacity(0.14))
                                )
                                .lineLimit(1)

                            if Formatters.shouldShowSecondaryQuotaLabel(primaryQuota.label, badge: winBadge) {
                                Text(primaryQuota.label)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            if let pace, pace.status != .unknown {
                                let paceColor = Theme.color(for: pace.status)
                                Text(pace.shortLabel)
                                    .font(.system(size: 9, weight: .semibold).monospacedDigit())
                                    .foregroundStyle(paceColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(paceColor.opacity(0.13))
                                    )
                                    .lineLimit(1)
                                    .help(Theme.paceTooltip(for: pace))
                            }
                        }
                    }

                    Spacer(minLength: 4)

                    VStack(alignment: .trailing, spacing: 1) {
                        Text(remainingLabel)
                            .font(.caption2.monospacedDigit().weight(.bold))
                            .foregroundStyle(statusColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(statusColor.opacity(0.14))
                            )

                        if let reset = Formatters.resetCountdown(primaryQuota.resetsAt) {
                            Text(reset)
                                .font(.system(size: 9.5).monospacedDigit())
                                .foregroundStyle(.tertiary)
                                .lineLimit(1)
                        }
                    }
                }

                MetricBar(
                    fraction: barFrac,
                    tint: primaryQuota.status == .exhausted ? Theme.hotEnd : nil,
                    height: 5,
                    paceMarkerFraction: pace?.elapsedFraction
                )
                .padding(.leading, 27)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func microPill(icon: String, text: String, color: Color) -> some View {
        HStack(spacing: 2.5) {
            Image(systemName: icon)
                .font(.system(size: 8.5, weight: .semibold))
            Text(text)
                .font(.system(size: 9.5, weight: .medium))
                .lineLimit(1)
        }
        .foregroundStyle(color)
        .padding(.horizontal, 5)
        .padding(.vertical, 2)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.13))
        )
    }
}
