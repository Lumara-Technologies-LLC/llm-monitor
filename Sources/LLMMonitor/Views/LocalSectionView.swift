import LLMMonitorCore
import SwiftUI

struct LocalSectionView: View {
    let local: LocalTelemetry
    let config: AppConfig

    private var gpu: LocalGPUStatus { local.gpu }

    private var agentProcesses: [LocalProcessInfo] {
        local.runningProcesses.filter { $0.category.lowercased() == "agent" }
    }

    private var runtimeProcesses: [LocalProcessInfo] {
        local.runningProcesses.filter { $0.category.lowercased() != "agent" }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            gpuHeroCard
            memoryAndThermalCard
            openAIAppsCard
            localInferenceServersCard
        }
    }

    private var gpuHeroCard: some View {
        SectionCard(
            title: "Apple Silicon GPU",
            subtitle: gpu.coreCount > 0 ? "\(gpu.name) · \(gpu.coreCount) cores" : gpu.name,
            icon: "cpu.fill",
            accent: Theme.coolStart,
            trailing: AnyView(
                HStack(spacing: 5) {
                    if gpu.recoveryCount > 0 {
                        Text("\(gpu.recoveryCount) recov")
                            .font(.caption2.monospacedDigit().weight(.semibold))
                            .foregroundStyle(.orange)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Capsule(style: .continuous).fill(Color.orange.opacity(0.14)))
                    }
                    HealthBadge(health: gpu.available ? .online : .offline, compact: false)
                }
            )
        ) {
            if !config.enableLocalGPU {
                Text("Local GPU monitoring is disabled in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if !gpu.available {
                Text("IOAccelerator metrics unavailable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                HStack(alignment: .center, spacing: 14) {
                    RadialGaugeView(
                        fraction: gpu.deviceUtilizationPct / 100.0,
                        valueText: Formatters.percent(gpu.deviceUtilizationPct),
                        label: "GPU",
                        size: 76,
                        lineWidth: 6.5
                    )

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("Utilization Trend")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if let peak = local.utilizationHistory.max(), peak > 0 {
                                Text("Peak \(Formatters.percent(peak))")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        GPUSparklineView(
                            samples: local.utilizationHistory,
                            tint: Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0),
                            height: 44
                        )
                    }
                }

                Divider().opacity(0.35)

                HStack(spacing: 10) {
                    statTile(
                        label: "Renderer",
                        value: gpu.rendererUtilizationPct.map { Formatters.percent($0) } ?? "--"
                    )
                    statTile(
                        label: "Tiler",
                        value: gpu.tilerUtilizationPct.map { Formatters.percent($0) } ?? "--"
                    )
                    statTile(
                        label: "GPU In-Use",
                        value: Formatters.bytes(gpu.gpuInUseBytes)
                    )
                    statTile(
                        label: "GPU Alloc",
                        value: Formatters.bytes(gpu.gpuAllocBytes)
                    )
                }
            }
        }
    }

    private var memoryAndThermalCard: some View {
        let memTotal = max(gpu.unifiedMemoryTotalBytes, 1)
        let memFraction = Double(gpu.unifiedMemoryUsedBytes) / Double(memTotal)

        return SectionCard(
            title: "Unified Memory & Thermal",
            icon: "memorychip",
            accent: Theme.color(for: gpu.memoryPressure),
            trailing: AnyView(
                HStack(spacing: 6) {
                    statusPill(
                        icon: "gauge.medium",
                        title: gpu.memoryPressure.rawValue.capitalized,
                        color: Theme.color(for: gpu.memoryPressure)
                    )
                    statusPill(
                        icon: "thermometer.medium",
                        title: gpu.thermalState.rawValue.capitalized,
                        color: Theme.color(for: gpu.thermalState)
                    )
                }
            )
        ) {
            if gpu.unifiedMemoryTotalBytes > 0 {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(Formatters.bytes(gpu.unifiedMemoryUsedBytes)) / \(Formatters.bytes(gpu.unifiedMemoryTotalBytes))")
                        .font(.callout.monospacedDigit().weight(.semibold))
                    Spacer()
                    Text("\(Formatters.percent(memFraction * 100)) used")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(.secondary)
                }
                MetricBar(fraction: memFraction, height: 7)
            } else {
                Text("System memory metrics unavailable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var openAIAppsCard: some View {
        SectionCard(
            title: "Open AI Apps & Coding Agents",
            subtitle: agentProcesses.isEmpty ? "None detected" : "\(agentProcesses.count) active",
            icon: "app.badge.checkmark.fill",
            accent: Theme.coolEnd
        ) {
            if agentProcesses.isEmpty {
                HStack(spacing: 6) {
                    Image(systemName: "moon.zzz.fill")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                    Text("No active AI apps or coding agents detected on this Mac.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            } else {
                FlowLayout(spacing: 7) {
                    ForEach(agentProcesses) { proc in
                        HStack(spacing: 6) {
                            VendorBadgeView(providerID: proc.name, size: 18)

                            Circle()
                                .fill(Theme.color(for: .online))
                                .frame(width: 6, height: 6)

                            Text(proc.name)
                                .font(.caption.weight(.medium))
                                .lineLimit(1)

                            if proc.instanceCount > 1 {
                                Text("×\(proc.instanceCount)")
                                    .font(.caption2.monospacedDigit().weight(.semibold))
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 1)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(Color.primary.opacity(0.08))
                                    )
                            }
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 5)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.045))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                        )
                        .help("PID \(proc.id): \(proc.command)")
                    }
                }
            }
        }
    }

    private var localInferenceServersCard: some View {
        let onlineRuntimes = local.runtimes.filter { $0.health == .online }.count
        return SectionCard(
            title: "Local Inference Servers",
            subtitle: "\(onlineRuntimes)/\(local.runtimes.count) endpoints online",
            icon: "terminal.fill",
            accent: Color(red: 0.48, green: 0.42, blue: 0.96)
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if !config.enableLocalRuntimes {
                    Text("Local runtime polling is disabled in Settings.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else if local.runtimes.isEmpty {
                    Text("No local inference endpoints configured or discovered.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(local.runtimes) { runtime in
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    HealthBadge(health: runtime.health, compact: true)
                                    Text(runtime.name)
                                        .font(.callout.weight(.semibold))
                                    Spacer()
                                    if runtime.recentRequestCount24h > 0 {
                                        Text("\(runtime.recentRequestCount24h) req/24h")
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                }

                                HStack(spacing: 8) {
                                    Text(runtime.endpoint)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                    Spacer()
                                    if let detail = runtime.errorDetail, !detail.isEmpty {
                                        Text(detail)
                                            .font(.caption2)
                                            .foregroundStyle(runtime.health == .online ? Color.secondary : Color.orange)
                                            .lineLimit(1)
                                    }
                                }

                                if !runtime.loadedModels.isEmpty {
                                    ForEach(runtime.loadedModels) { model in
                                        HStack(spacing: 6) {
                                            Image(systemName: "cube.fill")
                                                .font(.caption2)
                                                .foregroundStyle(Theme.coolStart)
                                            Text(model.name)
                                                .font(.caption.weight(.medium))
                                                .lineLimit(1)
                                            Spacer()
                                            if let vram = model.vramBytes {
                                                Text(Formatters.bytes(vram))
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                            }
                                            if let ctx = model.contextLength {
                                                Text("\(ctx / 1024)K ctx")
                                                    .font(.caption2.monospacedDigit())
                                                    .foregroundStyle(.tertiary)
                                            }
                                        }
                                        .padding(.leading, 14)
                                    }
                                } else if !runtime.availableModels.isEmpty {
                                    Text("Available: \(runtime.availableModels.prefix(4).joined(separator: ", "))\(runtime.availableModels.count > 4 ? " +\(runtime.availableModels.count - 4)" : "")")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                        .padding(.leading, 14)
                                }
                            }

                            if runtime.id != local.runtimes.last?.id {
                                Divider().opacity(0.35)
                            }
                        }
                    }
                }

                if !runtimeProcesses.isEmpty {
                    Divider().opacity(0.4)

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Detected Server Processes")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(.uppercase)

                        ForEach(runtimeProcesses) { proc in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Theme.color(for: .online))
                                    .frame(width: 6, height: 6)
                                Text(proc.name)
                                    .font(.caption.weight(.medium))
                                if proc.instanceCount > 1 {
                                    Text("×\(proc.instanceCount)")
                                        .font(.caption2.monospacedDigit().weight(.semibold))
                                        .foregroundStyle(.secondary)
                                }
                                Text("PID \(proc.id)")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                                Spacer()
                                Text(proc.command)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.middle)
                            }
                        }
                    }
                }
            }
        }
    }

    private func statTile(label: String, value: String) -> some View {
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

    private func statusPill(icon: String, title: String, color: Color) -> some View {
        HStack(spacing: 3) {
            Image(systemName: icon)
                .font(.system(size: 9, weight: .semibold))
            Text(title)
                .font(.caption2.weight(.medium))
        }
        .foregroundStyle(color)
        .padding(.horizontal, 6)
        .padding(.vertical, 2.5)
        .background(
            Capsule(style: .continuous)
                .fill(color.opacity(0.14))
        )
    }
}
