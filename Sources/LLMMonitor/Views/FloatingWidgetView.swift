import AppKit
import LLMMonitorCore
import SwiftUI

struct FloatingWidgetView: View {
    @Bindable var viewModel: MonitorViewModel
    var onDragStateChanged: ((Bool) -> Void)? = nil
    var onDragEnded: ((NSRect) -> Void)? = nil

    private var snapshot: TelemetrySnapshot { viewModel.snapshot }
    private var isCompact: Bool { viewModel.config.floatingWidgetCompact }

    private var openAIApps: [LocalProcessInfo] {
        snapshot.local.runningProcesses.filter { $0.category.lowercased() == "agent" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: isCompact ? 6 : 8) {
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
        .background(
            HUDDragArea(
                onDragStateChanged: onDragStateChanged,
                onDragEnded: onDragEnded
            )
        )
    }

    private var headerRow: some View {
        HStack(spacing: 6) {
            HStack(spacing: 6) {
                Circle()
                    .fill(Theme.color(for: snapshot.overallHealth))
                    .frame(width: 7, height: 7)

                Text("LLMMonitor")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.primary)

                if viewModel.isRefreshing {
                    ProgressView()
                        .controlSize(.mini)
                        .scaleEffect(0.7)
                } else if let updated = viewModel.lastUpdated {
                    Text(Formatters.relativeTime(updated))
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }

                if viewModel.config.floatingWidgetClickThrough {
                    Text("⌥ move")
                        .font(.system(size: 9, weight: .medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.07))
                        )
                        .opacity(0.75)
                        .lineLimit(1)
                }

                Spacer(minLength: 4)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            hudControls
        }
    }

    private var hudControls: some View {
        HStack(spacing: 4) {
            hudControlButton(symbol: "arrow.clockwise", help: "Refresh Now") {
                Task { await viewModel.refreshNow() }
            }
            hudControlButton(
                symbol: viewModel.config.floatingWidgetClickThrough ? "cursorarrow.slash" : "cursorarrow",
                help: viewModel.config.floatingWidgetClickThrough
                    ? "Click-Through Enabled (hold ⌥ Option to move or click HUD)"
                    : "Enable Click-Through (clicks pass straight through HUD)"
            ) {
                viewModel.setFloatingWidgetClickThrough(!viewModel.config.floatingWidgetClickThrough)
            }
            hudControlButton(
                symbol: isCompact ? "rectangle.expand.vertical" : "rectangle.compress.vertical",
                help: isCompact ? "Expand HUD" : "Compact HUD"
            ) {
                viewModel.setFloatingWidgetCompact(!isCompact)
            }
            hudControlButton(symbol: "xmark", help: "Hide Floating HUD") {
                viewModel.isFloatingWidgetVisible = false
            }
        }
    }

    private func hudControlButton(symbol: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(Color.primary.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .help(help)
    }

    // MARK: - Compact Mode (3 clean rows)

    private var compactSummaryRows: some View {
        VStack(alignment: .leading, spacing: 6) {
            // Row 1: Local GPU + Unified RAM
            HStack(spacing: 6) {
                Image(systemName: "cpu.fill")
                    .font(.caption2)
                    .foregroundStyle(Theme.coolStart)
                    .frame(width: 13)
                Text("Local")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                let gpu = snapshot.local.gpu
                if gpu.available {
                    Text("GPU \(Formatters.percent(gpu.deviceUtilizationPct))")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0))
                } else {
                    Text("GPU --%")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                if gpu.unifiedMemoryTotalBytes > 0 {
                    Text("· \(Formatters.bytes(gpu.unifiedMemoryUsedBytes))/\(Formatters.bytes(gpu.unifiedMemoryTotalBytes))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            // Row 2: Fleet GPUs + VRAM/Watts/Temp + Models
            HStack(spacing: 6) {
                Image(systemName: "server.rack")
                    .font(.caption2)
                    .foregroundStyle(Color(red: 0.46, green: 0.76, blue: 0.18))
                    .frame(width: 13)
                Text("Fleet")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                let remote = snapshot.remote
                if remote.totalGPUs > 0 {
                    let vramPct = remote.totalVRAMTotalMiB > 0
                        ? (remote.totalVRAMUsedMiB / remote.totalVRAMTotalMiB) * 100.0
                        : 0
                    Text("\(remote.totalGPUs)G \(Formatters.percent(vramPct))")
                        .font(.caption2.monospacedDigit().weight(.bold))
                        .foregroundStyle(Theme.utilizationColor(vramPct / 100.0))
                    Text("· \(Int(remote.totalPowerDrawW.rounded()))W")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                    if remote.maxTempC > 0 {
                        Text("· \(Int(remote.maxTempC.rounded()))°C")
                            .font(.caption2.monospacedDigit().weight(.medium))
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

            // Row 3: Cloud & Tightest Limit Pill
            HStack(spacing: 6) {
                Image(systemName: "gauge.with.dots.needle.67percent")
                    .font(.caption2)
                    .foregroundStyle(Color(red: 0.48, green: 0.42, blue: 0.96))
                    .frame(width: 13)
                Text("Limits")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                let cloud = snapshot.cloud
                let totalTok = cloud.totalInputTokens24h + cloud.totalOutputTokens24h
                Text("\(Formatters.tokens(totalTok)) · \(Formatters.currency(cloud.totalEstimatedCostUSD24h))")
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)

                if let tightest = tightestQuota {
                    let pillColor = Theme.color(for: tightest.status, usedFraction: tightest.usedFraction)
                    let remText = Formatters.remainingText(status: tightest.status, usedFraction: tightest.usedFraction)
                    let winBadge = Formatters.quotaWindowBadge(for: tightest)
                    Text("\(Theme.vendorStyle(for: tightest.provider).shortName) \(winBadge.shortCode) \(remText)")
                        .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                        .foregroundStyle(pillColor)
                        .padding(.horizontal, 5.5)
                        .padding(.vertical, 1.5)
                        .background(Capsule(style: .continuous).fill(pillColor.opacity(0.16)))
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Expanded Mode

    private var expandedContent: some View {
        VStack(alignment: .leading, spacing: 8) {
            // Local GPU + Sparkline
            VStack(alignment: .leading, spacing: 4) {
                let gpu = snapshot.local.gpu
                HStack(spacing: 6) {
                    Image(systemName: "cpu.fill")
                        .font(.caption2)
                        .foregroundStyle(Theme.coolStart)
                    Text(gpu.name)
                        .font(.caption2.weight(.semibold))
                        .lineLimit(1)
                    Spacer()
                    Text(gpu.available ? "GPU \(Formatters.percent(gpu.deviceUtilizationPct))" : "GPU --%")
                        .font(.caption2.monospacedDigit().weight(.bold))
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
                    height: 22
                )
            }

            Divider().opacity(0.22)

            // Visual GPU Fleet Micro-Grid
            VStack(alignment: .leading, spacing: 5) {
                let remote = snapshot.remote
                HStack {
                    Image(systemName: "server.rack")
                        .font(.caption2)
                        .foregroundStyle(Color(red: 0.46, green: 0.76, blue: 0.18))
                    Text("GPU Fleet")
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    if remote.totalGPUs > 0 {
                        let costSuffix: String = {
                            guard remote.totalPowerDrawW > 0, viewModel.config.electricityRateCentsPerKWh > 0 else {
                                return ""
                            }
                            let powerCost = PowerCostCalculator.estimate(
                                watts: remote.totalPowerDrawW,
                                centsPerKWh: viewModel.config.electricityRateCentsPerKWh
                            )
                            return " · \(PowerCostCalculator.formatHourly(powerCost.usdPerHour))"
                        }()
                        Text("\(remote.totalGPUs)G · \(Int(remote.totalPowerDrawW.rounded()))W · \(Int(remote.maxTempC.rounded()))°C\(costSuffix)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("Offline")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }

                if !remote.hosts.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(remote.hosts.prefix(3)) { host in
                            let frac = host.vramTotalMiB > 0 ? host.vramUsedMiB / host.vramTotalMiB : 0
                            HStack(spacing: 6) {
                                Text(host.host)
                                    .font(.caption2.weight(.medium))
                                    .frame(width: 66, alignment: .leading)
                                    .lineLimit(1)

                                // Individual GPU micro-pips
                                if !host.devices.isEmpty {
                                    HStack(spacing: 2.5) {
                                        ForEach(host.devices) { gpu in
                                            gpuMicroPip(gpu)
                                        }
                                    }
                                    Spacer(minLength: 2)
                                } else {
                                    MetricBar(fraction: frac, height: 5, animated: false)
                                }

                                Text(Formatters.percent(frac * 100))
                                    .font(.caption2.monospacedDigit().weight(.medium))
                                    .foregroundStyle(.secondary)
                                    .frame(width: 30, alignment: .trailing)
                            }
                        }
                    }
                }

                if !remote.activeModels.isEmpty {
                    Text(remote.activeModels.prefix(3).map(\.model).joined(separator: " · "))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            // Open AI Apps Pill Row (when any are open)
            if !openAIApps.isEmpty {
                Divider().opacity(0.22)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(openAIApps.prefix(6)) { app in
                            HStack(spacing: 4) {
                                Circle()
                                    .fill(Theme.color(for: .online))
                                    .frame(width: 5, height: 5)
                                Text(app.name)
                                    .font(.system(size: 10, weight: .medium))
                                    .lineLimit(1)
                                if app.instanceCount > 1 {
                                    Text("×\(app.instanceCount)")
                                        .font(.system(size: 9, weight: .bold).monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Theme.color(for: .online).opacity(0.12))
                            )
                        }
                    }
                }
            }

            Divider().opacity(0.22)

            // Best Route Now + Top 5 Provider Limits
            VStack(alignment: .leading, spacing: 4.5) {
                if let best = viewModel.routeSummary.best {
                    let routeColor = best.isTight ? Theme.warmEnd : Theme.coolEnd
                    HStack(spacing: 5) {
                        Image(systemName: "sparkles")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(routeColor)
                        Text("Best")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                        Text(best.title)
                            .font(.caption2.weight(.semibold))
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(best.detail)
                            .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                            .foregroundStyle(routeColor)
                            .padding(.horizontal, 5.5)
                            .padding(.vertical, 1.5)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(routeColor.opacity(0.14))
                            )
                            .lineLimit(1)
                    }
                }

                HStack {
                    Image(systemName: "gauge.with.dots.needle.67percent")
                        .font(.caption2)
                        .foregroundStyle(Color(red: 0.48, green: 0.42, blue: 0.96))
                    Text("Provider Limits")
                        .font(.caption2.weight(.semibold))
                    Spacer()
                    let totalTok = snapshot.cloud.totalInputTokens24h + snapshot.cloud.totalOutputTokens24h
                    Text("24h: \(Formatters.tokens(totalTok)) · \(Formatters.currency(snapshot.cloud.totalEstimatedCostUSD24h))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                }

                if topProviderQuotas.isEmpty {
                    Text("No active quota windows")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                } else {
                    ForEach(topProviderQuotas.prefix(4)) { quota in
                        let used = quota.status == .exhausted ? 1.0 : (quota.usedFraction ?? 0)
                        let color = Theme.color(for: quota.status, usedFraction: quota.usedFraction)
                        let remText = Formatters.remainingText(status: quota.status, usedFraction: quota.usedFraction)
                        let shortReset = Formatters.shortResetCountdown(quota.resetsAt)
                        let winBadge = Formatters.quotaWindowBadge(for: quota)

                        HStack(spacing: 5) {
                            Text(winBadge.shortCode)
                                .font(.system(size: 8.5, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(winBadge.color)
                                .padding(.horizontal, 4.5)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(winBadge.color.opacity(0.16))
                                )
                                .fixedSize()

                            Text(Theme.vendorStyle(for: quota.provider).shortName)
                                .font(.caption2.weight(.medium))
                                .lineLimit(1)

                            Spacer(minLength: 2)

                            if let shortReset {
                                Text(shortReset)
                                    .font(.system(size: 9.5).monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }

                            MetricBar(
                                fraction: used,
                                tint: quota.status == .exhausted ? Theme.hotEnd : nil,
                                height: 4,
                                animated: false
                            )
                            .frame(width: 48)

                            Text(remText)
                                .font(.system(size: 9.5, weight: .semibold).monospacedDigit())
                                .foregroundStyle(color)
                                .frame(width: 50, alignment: .trailing)
                                .lineLimit(1)
                        }
                    }
                }
            }
        }
    }

    private func gpuMicroPip(_ gpu: RemoteGPUDevice) -> some View {
        let vramFrac = gpu.vramTotalMiB > 0 ? min(max(gpu.vramUsedMiB / gpu.vramTotalMiB, 0), 1) : 0
        let utilFrac = gpu.utilizationPct.map { min(max($0 / 100.0, 0), 1) } ?? vramFrac
        let load = max(utilFrac, vramFrac)
        let pipColor = Theme.utilizationColor(load)

        return ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(Color.primary.opacity(0.12))
            RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                .fill(pipColor)
                .frame(height: max(3, 14 * load))
        }
        .frame(width: 10, height: 14)
        .help("\(gpu.host) GPU \(gpu.index) · \(Formatters.shortGPUName(gpu.name)) · VRAM \(Formatters.percent(vramFrac * 100))")
    }

    private var allQuotas: [CloudQuotaWindow] {
        snapshot.cloud.providers.flatMap(\.quotas)
    }

    private var tightestQuota: CloudQuotaWindow? {
        allQuotas
            .filter { $0.usedFraction != nil || $0.status == .exhausted }
            .max { lhs, rhs in
                let l = lhs.status == .exhausted ? 2.0 : (lhs.usedFraction ?? -1.0)
                let r = rhs.status == .exhausted ? 2.0 : (rhs.usedFraction ?? -1.0)
                return l < r
            }
    }

    private var topProviderQuotas: [CloudQuotaWindow] {
        allQuotas.sorted { lhs, rhs in
            let l = lhs.status == .exhausted ? 2.0 : (lhs.usedFraction ?? -1.0)
            let r = rhs.status == .exhausted ? 2.0 : (rhs.usedFraction ?? -1.0)
            if l != r { return l > r }
            return lhs.provider < rhs.provider
        }
    }
}

private struct HUDDragArea: NSViewRepresentable {
    var onDragStateChanged: ((Bool) -> Void)?
    var onDragEnded: ((NSRect) -> Void)?

    func makeNSView(context: Context) -> HUDDragNSView {
        let view = HUDDragNSView()
        view.onDragStateChanged = onDragStateChanged
        view.onDragEnded = onDragEnded
        return view
    }

    func updateNSView(_ nsView: HUDDragNSView, context: Context) {
        nsView.onDragStateChanged = onDragStateChanged
        nsView.onDragEnded = onDragEnded
    }
}

private final class HUDDragNSView: NSView {
    var onDragStateChanged: ((Bool) -> Void)?
    var onDragEnded: ((NSRect) -> Void)?

    private var dragStartMouseLocation: NSPoint?
    private var dragStartWindowOrigin: NSPoint?

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override func mouseDown(with event: NSEvent) {
        guard let window else { return }
        dragStartMouseLocation = NSEvent.mouseLocation
        dragStartWindowOrigin = window.frame.origin
        onDragStateChanged?(true)
    }

    override func mouseDragged(with event: NSEvent) {
        guard let window,
              let startMouse = dragStartMouseLocation,
              let startOrigin = dragStartWindowOrigin else { return }
        let currentMouse = NSEvent.mouseLocation
        let newOrigin = NSPoint(
            x: startOrigin.x + (currentMouse.x - startMouse.x),
            y: startOrigin.y + (currentMouse.y - startMouse.y)
        )
        window.setFrameOrigin(newOrigin)
    }

    override func mouseUp(with event: NSEvent) {
        dragStartMouseLocation = nil
        dragStartWindowOrigin = nil
        if let window {
            onDragEnded?(window.frame)
        }
        onDragStateChanged?(false)
    }
}
