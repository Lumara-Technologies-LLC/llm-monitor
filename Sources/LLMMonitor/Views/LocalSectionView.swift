import LLMMonitorCore
import SwiftUI

struct LocalSectionView: View {
    let local: LocalTelemetry
    let config: AppConfig

    private var gpu: LocalGPUStatus { local.gpu }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            gpuCard
            memoryAndThermalCard
            runtimesCard
            processesCard
        }
    }

    private var gpuCard: some View {
        SectionCard(
            title: "Apple Silicon GPU",
            subtitle: gpu.coreCount > 0 ? "\(gpu.name) · \(gpu.coreCount) cores" : gpu.name,
            trailing: AnyView(
                Text(gpu.available ? Formatters.percent(gpu.deviceUtilizationPct) : "--%")
                    .font(.system(.title3, design: .rounded).monospacedDigit().weight(.semibold))
                    .foregroundStyle(gpu.available ? Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0) : .secondary)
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
                MetricBar(fraction: gpu.deviceUtilizationPct / 100.0, height: 7)

                if !local.utilizationHistory.isEmpty {
                    GPUSparklineView(
                        samples: local.utilizationHistory,
                        tint: Theme.utilizationColor(gpu.deviceUtilizationPct / 100.0),
                        height: 36
                    )
                    .padding(.top, 2)
                }

                HStack(spacing: 12) {
                    statChip(
                        label: "Renderer",
                        value: gpu.rendererUtilizationPct.map { Formatters.percent($0) } ?? "--"
                    )
                    statChip(
                        label: "Tiler",
                        value: gpu.tilerUtilizationPct.map { Formatters.percent($0) } ?? "--"
                    )
                    statChip(
                        label: "GPU In-Use",
                        value: Formatters.bytes(gpu.gpuInUseBytes)
                    )
                    statChip(
                        label: "GPU Alloc",
                        value: Formatters.bytes(gpu.gpuAllocBytes)
                    )
                }

                if gpu.recoveryCount > 0 {
                    Text("GPU recoveries: \(gpu.recoveryCount)")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.orange)
                }
            }
        }
    }

    private var memoryAndThermalCard: some View {
        let memTotal = max(gpu.unifiedMemoryTotalBytes, 1)
        let memFraction = Double(gpu.unifiedMemoryUsedBytes) / Double(memTotal)

        return SectionCard(
            title: "Unified Memory & Thermal",
            trailing: AnyView(
                HStack(spacing: 6) {
                    pillTag(
                        title: "Pressure: \(gpu.memoryPressure.rawValue.capitalized)",
                        color: Theme.color(for: gpu.memoryPressure)
                    )
                    pillTag(
                        title: "Thermal: \(gpu.thermalState.rawValue.capitalized)",
                        color: Theme.color(for: gpu.thermalState)
                    )
                }
            )
        ) {
            if gpu.unifiedMemoryTotalBytes > 0 {
                HStack {
                    Text("\(Formatters.bytes(gpu.unifiedMemoryUsedBytes)) / \(Formatters.bytes(gpu.unifiedMemoryTotalBytes))")
                        .font(.callout.monospacedDigit().weight(.medium))
                    Spacer()
                    Text(Formatters.percent(memFraction * 100))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
                MetricBar(
                    fraction: memFraction,
                    tint: Theme.color(for: gpu.memoryPressure),
                    height: 6
                )
            } else {
                Text("System memory metrics unavailable.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var runtimesCard: some View {
        SectionCard(
            title: "Local Runtimes",
            subtitle: "\(local.runtimes.filter { $0.health == .online }.count)/\(local.runtimes.count) online"
        ) {
            if !config.enableLocalRuntimes {
                Text("Local runtime polling is disabled in Settings.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else if local.runtimes.isEmpty {
                Text("No local runtimes configured or discovered.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(local.runtimes) { runtime in
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                HealthBadge(health: runtime.health, compact: true)
                                Text(runtime.name)
                                    .font(.callout.weight(.medium))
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
                                            .foregroundStyle(Color.accentColor)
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
                            Divider().opacity(0.4)
                        }
                    }
                }
            }
        }
    }

    private var processesCard: some View {
        SectionCard(
            title: "Running LLM Processes",
            subtitle: "\(local.runningProcesses.count)"
        ) {
            if local.runningProcesses.isEmpty {
                Text("No matching local LLM processes detected.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(local.runningProcesses) { proc in
                        HStack(spacing: 8) {
                            Text("PID \(proc.id)")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                            Text(proc.name)
                                .font(.caption.weight(.medium))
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

    private func statChip(label: String, value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(label)
                .font(.caption2)
                .foregroundStyle(.tertiary)
            Text(value)
                .font(.caption.monospacedDigit().weight(.medium))
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func pillTag(title: String, color: Color) -> some View {
        Text(title)
            .font(.caption2.weight(.medium))
            .foregroundStyle(color)
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .background(
                Capsule(style: .continuous)
                    .fill(color.opacity(0.14))
            )
    }
}
