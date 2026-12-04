import AppKit
import LLMMonitorCore
import ServiceManagement
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: MonitorViewModel

    private enum SettingsPane: String, CaseIterable, Identifiable {
        case general = "General & HUD"
        case fleet = "Remote Fleet"
        case sourcesPrivacy = "Sources & Privacy"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .general: return "slider.horizontal.3"
            case .fleet: return "server.rack"
            case .sourcesPrivacy: return "lock.shield.fill"
            }
        }

        var accent: Color {
            switch self {
            case .general: return Theme.coolStart
            case .fleet: return Color(red: 0.46, green: 0.76, blue: 0.18)
            case .sourcesPrivacy: return Theme.warmStart
            }
        }

        var subtitle: String {
            switch self {
            case .general: return "Startup, floating HUD, alerts, electricity rate, and polling"
            case .fleet: return "Connect GPU dashboards, vLLM, TabbyAPI, Ollama, LiteLLM, and DCGM"
            case .sourcesPrivacy: return "Local runtimes, CLI harnesses, security guardrails, and config storage"
            }
        }
    }

    private struct QuickPreset: Identifiable {
        let id: String
        let title: String
        let icon: String
        let kind: CustomRemoteEndpoint.Kind
        let defaultName: String
        let urlTemplate: String
    }

    private struct HarnessDescriptor: Identifiable {
        let id: String
        let name: String
        let providerKey: String
        let sourceNote: String
    }

    private enum ValidationFeedback {
        case success(String)
        case error(String)
    }

    private static let quickPresets: [QuickPreset] = [
        QuickPreset(id: "vllm", title: "vLLM", icon: "bolt.fill", kind: .vllm, defaultName: "vLLM Server", urlTemplate: "http://192.168.1.10:8000"),
        QuickPreset(id: "tabby", title: "TabbyAPI", icon: "cpu", kind: .openAICompatible, defaultName: "TabbyAPI", urlTemplate: "http://192.168.1.10:5000"),
        QuickPreset(id: "ollama", title: "Ollama", icon: "terminal", kind: .ollama, defaultName: "Remote Ollama", urlTemplate: "http://192.168.1.10:11434"),
        QuickPreset(id: "gateway", title: "LiteLLM / Gateway", icon: "arrow.triangle.branch", kind: .gateway, defaultName: "LLM Gateway", urlTemplate: "http://192.168.1.10:4000"),
        QuickPreset(id: "dcgm", title: "DCGM / NVIDIA", icon: "memorychip", kind: .prometheusGPU, defaultName: "GPU Exporter", urlTemplate: "http://192.168.1.10:9400/metrics"),
        QuickPreset(id: "fleet", title: "Fleet Dashboard", icon: "server.rack", kind: .fleetDashboard, defaultName: "Fleet Dashboard", urlTemplate: "http://192.168.1.10:8765"),
        QuickPreset(id: "agent", title: "Agent / Health", icon: "waveform.path.ecg", kind: .hermesDashboard, defaultName: "Agent Gateway", urlTemplate: "http://192.168.1.10:9119")
    ]

    private static let supportedHarnesses: [HarnessDescriptor] = [
        HarnessDescriptor(id: "claude", name: "Claude Code", providerKey: "anthropic", sourceNote: "Reads ~/.claude session JSONL & quota snapshots (read-only)"),
        HarnessDescriptor(id: "codex", name: "Codex CLI / OpenAI", providerKey: "openai", sourceNote: "Reads ~/.codex session & rate-limit windows (read-only)"),
        HarnessDescriptor(id: "antigravity", name: "Antigravity (agy)", providerKey: "antigravity", sourceNote: "Reads ~/.gemini/antigravity-cli quota & model usage"),
        HarnessDescriptor(id: "opencode", name: "OpenCode", providerKey: "opencode", sourceNote: "Reads ~/.local/share/opencode SQLite usage DB"),
        HarnessDescriptor(id: "omp", name: "OMP", providerKey: "omp", sourceNote: "Reads ~/.omp local usage & provider cache"),
        HarnessDescriptor(id: "cursor", name: "Cursor", providerKey: "cursor", sourceNote: "Reads local Cursor usage logs & active process"),
        HarnessDescriptor(id: "deepseek", name: "DeepSeek", providerKey: "deepseek", sourceNote: "Aggregates DeepSeek token usage across local harnesses"),
        HarnessDescriptor(id: "xai", name: "xAI / Grok", providerKey: "xai", sourceNote: "Aggregates xAI usage & passive reachability"),
        HarnessDescriptor(id: "gemini", name: "Google Gemini", providerKey: "google", sourceNote: "Aggregates Gemini usage & passive reachability")
    ]

    @State private var selectedPane: SettingsPane = .fleet
    @State private var draft: AppConfig
    @State private var electricityRateText: String
    @State private var launchAtLogin: Bool = false
    @State private var launchAtLoginMessage: String?

    @State private var newEndpointName: String = ""
    @State private var newEndpointKind: CustomRemoteEndpoint.Kind = .vllm
    @State private var newEndpointURL: String = ""
    @State private var validationFeedback: ValidationFeedback?

    @State private var editingEndpointID: UUID?
    @State private var editName: String = ""
    @State private var editKind: CustomRemoteEndpoint.Kind = .openAICompatible
    @State private var editURL: String = ""
    @State private var editError: String?

    @State private var testingTargets: Set<String> = []
    @State private var probeResults: [String: EndpointProbeResult] = [:]

    @State private var saveStatusMessage: String?
    @State private var showResetConfirmation: Bool = false
    @State private var copiedSetupPrompt: Bool = false
    @State private var copiedPromptResetTask: Task<Void, Never>?
    @State private var showSetupPromptPreview: Bool = false

    private static let aiSetupPrompt: String = """
    Help me set up LLMMonitor on my Mac.

    1. Read my existing config at ~/Library/Application Support/LLMMonitor/config.json (if present) and preserve any working settings.
    2. Check which local LLM runtimes are running on localhost (Ollama on :11434, LM Studio on :1234, llama.cpp/OpenAI-compatible servers) and ask me for any remote GPU or LLM server URLs on my LAN or Tailscale (vLLM, TabbyAPI, Ollama, LiteLLM/gateway, NVIDIA DCGM/Prometheus /metrics, or a Fleet Dashboard).
    3. Test each candidate endpoint with read-only HTTP GET requests (/v1/models, /api/tags, /metrics, /api/nodes, or /health) before adding it. Never read or store API keys, .env files, tokens, or auth.json.
    4. Optionally ask for my local electricity rate in cents/kWh (default 16.84) for GPU power cost estimates.
    5. Update ~/Library/Application Support/LLMMonitor/config.json using only valid LLMMonitor fields:
       - fleetDashboardURL (optional string)
       - customEndpoints: array of { "id": "<UUID>", "name": "<label>", "kind": "<kind>", "baseURL": "http(s)://...", "enabled": true }
       - Valid kind values: fleetDashboard, gateway, openAICompatible, ollama, vllm, prometheusGPU, hermesDashboard, healthJSON
       - electricityRateCentsPerKWh (number, 0 to 500)
       - showFloatingWidgetOnLaunch, floatingWidgetCompact, floatingWidgetClickThrough, enableQuotaAlerts, enableThermalAlerts (booleans)
    6. Summarize what you connected and remind me to click Refresh (or relaunch LLMMonitor) so the new endpoints appear immediately.
    """

    init(viewModel: MonitorViewModel) {
        self.viewModel = viewModel
        self._draft = State(initialValue: viewModel.config)
        self._electricityRateText = State(initialValue: Self.formatRateInput(viewModel.config.electricityRateCentsPerKWh))
    }

    private var hasUnsavedChanges: Bool {
        draft != viewModel.config
    }

    private var configuredFleetCount: Int {
        let primary = draft.fleetDashboardURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0 : 1
        return primary + draft.customEndpoints.filter(\.enabled).count
    }

    private var onlineLocalRuntimeCount: Int {
        viewModel.snapshot.local.runtimes.filter { $0.health == .online }.count
    }

    private var activeCloudProviderCount: Int {
        viewModel.snapshot.cloud.providers.filter { provider in
            !provider.quotas.isEmpty || provider.tokens24h > 0 || provider.requests24h > 0 || provider.health == .online
        }.count
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
            Divider().opacity(0.35)
            detailArea
        }
        .frame(minWidth: 660, idealWidth: 760, minHeight: 520, idealHeight: 600)
        .onAppear {
            draft = viewModel.config
            electricityRateText = Self.formatRateInput(viewModel.config.electricityRateCentsPerKWh)
            saveStatusMessage = nil
            refreshLaunchAtLoginState()
        }
        .onChange(of: viewModel.config) { _, newValue in
            draft = newValue
            electricityRateText = Self.formatRateInput(newValue.electricityRateCentsPerKWh)
        }
        .confirmationDialog(
            "Reset all settings to defaults?",
            isPresented: $showResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("Reset to Defaults", role: .destructive) {
                draft = AppConfig.default
                electricityRateText = Self.formatRateInput(draft.electricityRateCentsPerKWh)
                viewModel.updateConfig(draft, triggerRefresh: true)
                probeResults.removeAll()
                validationFeedback = nil
                saveStatusMessage = "Reset to defaults"
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("This clears your primary Fleet Dashboard URL and all configured remote nodes from config.json.")
        }
    }

    // MARK: - Sidebar

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 9) {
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
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.white)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text("LLMMonitor")
                        .font(.subheadline.weight(.bold))
                    Text("Settings")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 10)
            .padding(.top, 34)
            .padding(.bottom, 10)

            ForEach(SettingsPane.allCases) { pane in
                sidebarRow(for: pane)
            }

            Spacer()

            VStack(alignment: .leading, spacing: 4) {
                let status = Theme.friendlyStatus(for: viewModel.snapshot)
                HStack(spacing: 6) {
                    Circle()
                        .fill(status.color)
                        .frame(width: 7, height: 7)
                    Text(status.label)
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                }
                if let updated = viewModel.lastUpdated {
                    Text("Synced \(Formatters.relativeTime(updated))")
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.horizontal, 12)
            .padding(.bottom, 14)
        }
        .padding(.horizontal, 8)
        .frame(width: 196)
    }

    private func sidebarRow(for pane: SettingsPane) -> some View {
        let isSelected = selectedPane == pane
        let badge = sidebarBadge(for: pane)

        return Button {
            withAnimation(.easeInOut(duration: 0.14)) {
                selectedPane = pane
            }
        } label: {
            HStack(spacing: 9) {
                ZStack {
                    RoundedRectangle(cornerRadius: 6, style: .continuous)
                        .fill(isSelected ? pane.accent : pane.accent.opacity(0.16))
                    Image(systemName: pane.icon)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(isSelected ? .white : pane.accent)
                }
                .frame(width: 22, height: 22)

                Text(pane.rawValue)
                    .font(.callout.weight(isSelected ? .semibold : .regular))
                    .foregroundStyle(isSelected ? .primary : .secondary)
                    .lineLimit(1)

                Spacer(minLength: 4)

                if let badge {
                    Text(badge)
                        .font(.caption2.monospacedDigit().weight(.semibold))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 1.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(Color.primary.opacity(0.08))
                        )
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background {
                if isSelected {
                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                        .fill(Color.primary.opacity(0.09))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func sidebarBadge(for pane: SettingsPane) -> String? {
        switch pane {
        case .general:
            return nil
        case .fleet:
            return configuredFleetCount > 0 ? "\(configuredFleetCount)" : nil
        case .sourcesPrivacy:
            let total = onlineLocalRuntimeCount + activeCloudProviderCount
            return total > 0 ? "\(total)" : nil
        }
    }

    // MARK: - Detail Area

    private var detailArea: some View {
        VStack(spacing: 0) {
            // Pane Header
            HStack(alignment: .center, spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(selectedPane.rawValue)
                        .font(.title3.weight(.bold))
                    Text(selectedPane.subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button {
                    Task { await viewModel.refreshNow() }
                } label: {
                    HStack(spacing: 5) {
                        if viewModel.isRefreshing {
                            ProgressView()
                                .controlSize(.small)
                                .scaleEffect(0.65)
                        } else {
                            Image(systemName: "arrow.clockwise")
                                .font(.caption.weight(.semibold))
                        }
                        Text("Refresh")
                            .font(.caption.weight(.medium))
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .liquidGlassCapsule(interactive: true)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 20)
            .padding(.top, 30)
            .padding(.bottom, 12)

            Divider().opacity(0.35)

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    switch selectedPane {
                    case .general:
                        generalPane
                    case .fleet:
                        fleetPane
                    case .sourcesPrivacy:
                        sourcesPrivacyPane
                    }
                }
                .padding(18)
            }

            Divider().opacity(0.35)

            footerBar
        }
    }

    private var footerBar: some View {
        HStack(spacing: 10) {
            if let saveStatusMessage {
                Label(saveStatusMessage, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(Theme.color(for: .online))
            } else if hasUnsavedChanges {
                Label("Unsaved changes", systemImage: "circle.fill")
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else {
                Text("Saved to config.json")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }

            Spacer()

            if hasUnsavedChanges {
                Button("Revert") {
                    draft = viewModel.config
                    electricityRateText = Self.formatRateInput(viewModel.config.electricityRateCentsPerKWh)
                    saveStatusMessage = nil
                }
            }

            Button("Save & Refresh") {
                applyChanges()
            }
            .buttonStyle(.borderedProminent)
            .keyboardShortcut("s", modifiers: .command)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 10)
    }

    // MARK: - General Pane

    private var generalPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCard(
                title: "Startup & Floating HUD",
                subtitle: "Launch behavior and desktop overlay preferences",
                icon: "macwindow",
                accent: Theme.coolStart
            ) {
                VStack(alignment: .leading, spacing: 9) {
                    Toggle("Launch LLMMonitor at Login", isOn: Binding(
                        get: { launchAtLogin },
                        set: { setLaunchAtLogin($0) }
                    ))
                    if let launchAtLoginMessage {
                        Text(launchAtLoginMessage)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    Divider().opacity(0.35)

                    Toggle("Show Floating HUD on Launch", isOn: $draft.showFloatingWidgetOnLaunch)
                    Toggle("Compact 3-Row Floating HUD", isOn: $draft.floatingWidgetCompact)
                    Toggle("Click-Through Floating HUD (hold ⌥ Option to move)", isOn: $draft.floatingWidgetClickThrough)
                    Toggle("Floating HUD Currently Visible", isOn: $viewModel.isFloatingWidgetVisible)
                }
                .font(.callout)
            }

            SectionCard(
                title: "Power Cost & Alerts",
                subtitle: "Electricity rate for GPU power cost and proactive macOS notifications",
                icon: "bolt.badge.clock.fill",
                accent: Theme.warmStart
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("Quota Reset, 80% Warning & Limit Alerts", isOn: $draft.enableQuotaAlerts)
                        Toggle("GPU Thermal Alerts (≥82°C Fleet or Critical Mac)", isOn: $draft.enableThermalAlerts)
                    }
                    .font(.callout)

                    Divider().opacity(0.35)

                    HStack(spacing: 8) {
                        Text("Electricity Rate")
                            .font(.callout)
                        Spacer()
                        TextField("16.84", text: $electricityRateText)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospacedDigit())
                            .multilineTextAlignment(.trailing)
                            .frame(width: 78)
                            .onChange(of: electricityRateText) { _, newValue in
                                let trimmed = newValue.trimmingCharacters(in: .whitespacesAndNewlines)
                                if let parsed = Double(trimmed), parsed.isFinite {
                                    draft.electricityRateCentsPerKWh = min(max(parsed, 0.0), 500.0)
                                }
                            }
                        Text("¢/kWh")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                    }

                    HStack(spacing: 6) {
                        ForEach([12.0, 16.84, 22.0, 30.0], id: \.self) { rate in
                            let selected = abs(draft.electricityRateCentsPerKWh - rate) < 0.01
                            Button {
                                draft.electricityRateCentsPerKWh = rate
                                electricityRateText = Self.formatRateInput(rate)
                            } label: {
                                Text("\(Self.formatRateInput(rate))¢")
                                    .font(.caption.monospacedDigit().weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Theme.coolStart : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .liquidGlassCapsule(tint: selected ? Theme.coolStart.opacity(0.22) : nil, interactive: true)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }

                    let liveWatts = viewModel.snapshot.remote.totalPowerDrawW
                    if liveWatts > 0 && draft.electricityRateCentsPerKWh > 0 {
                        let preview = PowerCostCalculator.estimate(
                            watts: liveWatts,
                            centsPerKWh: draft.electricityRateCentsPerKWh
                        )
                        Text("At \(Int(liveWatts.rounded()))W: \(PowerCostCalculator.formatHourly(preview.usdPerHour)) · \(PowerCostCalculator.formatDaily(preview.usdPerDay)) · ~\(PowerCostCalculator.formatMonthly(preview.usdPerMonth))")
                            .font(.caption2.monospacedDigit().weight(.medium))
                            .foregroundStyle(Theme.coolEnd)
                    } else {
                        Text("Used to estimate live GPU power cost across Overview, Fleet, and Floating HUD.")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            }

            SectionCard(
                title: "Polling & Timeouts",
                subtitle: "Refresh cadence across local, remote, and cloud collectors",
                icon: "timer",
                accent: Theme.coolEnd
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Poll Interval")
                            .font(.callout)
                        Spacer()
                        Text("\(Int(draft.pollIntervalSeconds.rounded()))s")
                            .font(.callout.monospacedDigit().weight(.semibold))
                    }

                    HStack(spacing: 6) {
                        ForEach([5.0, 10.0, 15.0, 30.0, 60.0], id: \.self) { sec in
                            let selected = Int(draft.pollIntervalSeconds.rounded()) == Int(sec)
                            Button {
                                draft.pollIntervalSeconds = sec
                            } label: {
                                Text("\(Int(sec))s")
                                    .font(.caption.monospacedDigit().weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Theme.coolStart : .secondary)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                                    .liquidGlassCapsule(tint: selected ? Theme.coolStart.opacity(0.22) : nil, interactive: true)
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                        Spacer()
                    }

                    Slider(value: $draft.pollIntervalSeconds, in: 5...120, step: 1)

                    Divider().opacity(0.35)

                    HStack {
                        Text("Network Request Timeout")
                            .font(.callout)
                        Spacer()
                        Text(String(format: "%.1fs", draft.requestTimeoutSeconds))
                            .font(.callout.monospacedDigit().weight(.semibold))
                    }
                    Slider(value: $draft.requestTimeoutSeconds, in: 1...15, step: 0.5)
                }
            }

            SectionCard(
                title: "Active Scopes",
                subtitle: "Enable or pause telemetry groups",
                icon: "checklist",
                accent: Color(red: 0.48, green: 0.42, blue: 0.96)
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    Toggle("Apple Silicon GPU (IOKit)", isOn: $draft.enableLocalGPU)
                    Toggle("Local LLM Runtimes & Open AI Apps", isOn: $draft.enableLocalRuntimes)
                    Toggle("Remote GPU Fleet, DCGM & Direct Nodes", isOn: $draft.enableRemoteFleet)
                    Toggle("Cloud Usage & Model Limits", isOn: $draft.enableCloudUsage)
                    Toggle("Passive Cloud API Reachability Probes (No Keys)", isOn: $draft.enableCloudReachabilityProbe)
                        .disabled(!draft.enableCloudUsage)
                }
                .font(.callout)
            }
        }
    }

    // MARK: - GPU Fleet & Nodes Pane

    private var aiSetupCard: some View {
        SectionCard(
            title: "Quick Setup with Your AI Assistant",
            subtitle: "Paste into Claude Code, Codex, Cursor, or OpenCode to auto-configure config.json",
            icon: "sparkles",
            accent: Color(red: 0.48, green: 0.42, blue: 0.96),
            trailing: AnyView(
                HStack(spacing: 6) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            showSetupPromptPreview.toggle()
                        }
                    } label: {
                        Text(showSetupPromptPreview ? "Hide" : "Preview")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 4)
                            .background(
                                Capsule(style: .continuous)
                                    .fill(Color.primary.opacity(0.06))
                            )
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(Self.aiSetupPrompt, forType: .string)
                        copiedSetupPrompt = true
                        copiedPromptResetTask?.cancel()
                        copiedPromptResetTask = Task {
                            try? await Task.sleep(for: .seconds(2))
                            guard !Task.isCancelled else { return }
                            copiedSetupPrompt = false
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: copiedSetupPrompt ? "checkmark" : "doc.on.doc")
                                .font(.system(size: 10, weight: .semibold))
                            Text(copiedSetupPrompt ? "Copied" : "Copy Prompt")
                                .font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(copiedSetupPrompt ? Theme.coolEnd : .white)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4.5)
                        .background(
                            Capsule(style: .continuous)
                                .fill(copiedSetupPrompt ? Theme.coolEnd.opacity(0.16) : Color(red: 0.48, green: 0.42, blue: 0.96))
                        )
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Copy the guided setup prompt to your clipboard")
                }
            )
        ) {
            if showSetupPromptPreview {
                Text(Self.aiSetupPrompt)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .textSelection(.enabled)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .fill(Color.primary.opacity(0.045))
                    )
            } else {
                Text("Detects local runtimes, tests your remote GPU or LLM endpoints read-only, and writes a valid config.json without reading API keys.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var fleetPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            aiSetupCard

            SectionCard(
                title: "Primary Fleet Dashboard (Optional)",
                subtitle: "Aggregated multi-host GPU & routing API",
                icon: "server.rack",
                accent: Color(red: 0.46, green: 0.76, blue: 0.18)
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        TextField("http://192.168.1.10:8765", text: $draft.fleetDashboardURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospaced())

                        testButton(
                            key: "primary-fleet",
                            disabled: draft.fleetDashboardURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            await runProbe(
                                key: "primary-fleet",
                                rawURL: draft.fleetDashboardURL,
                                kind: .fleetDashboard
                            )
                        }
                    }

                    if let result = probeResults["primary-fleet"] {
                        probeBadge(result)
                    }

                    Text("Exposes /api/nodes, /api/overview, /api/usage, and /api/routing. Leave blank if you only connect direct GPU exporters or inference servers below.")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            SectionCard(
                title: "Connected Nodes & Exporters",
                subtitle: "\(draft.customEndpoints.count) configured · \(draft.customEndpoints.filter(\.enabled).count) enabled",
                icon: "network",
                accent: Theme.coolStart
            ) {
                if draft.customEndpoints.isEmpty {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("No remote nodes configured yet.")
                            .font(.callout.weight(.medium))
                        Text("Pick a Quick-Connect preset below to add vLLM, TabbyAPI, Ollama, LiteLLM, or a Prometheus/DCGM GPU exporter over LAN or Tailscale.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.vertical, 4)
                } else {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach($draft.customEndpoints) { $endpoint in
                            endpointRow($endpoint)
                        }
                    }
                }
            }

            SectionCard(
                title: "Add Remote Connection",
                subtitle: "Quick-fill a server template, test reachability, and connect",
                icon: "plus.circle.fill",
                accent: Theme.warmStart
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    // Quick-connect presets
                    FlowLayout(spacing: 6) {
                        ForEach(Self.quickPresets) { preset in
                            let isActive = newEndpointKind == preset.kind && newEndpointName == preset.defaultName
                            Button {
                                newEndpointKind = preset.kind
                                newEndpointName = preset.defaultName
                                if newEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                                    || Self.quickPresets.contains(where: { $0.urlTemplate == newEndpointURL }) {
                                    newEndpointURL = preset.urlTemplate
                                }
                                probeResults.removeValue(forKey: "draft-new")
                                validateDraftURLPreview(newEndpointURL)
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: preset.icon)
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(preset.title)
                                        .font(.caption.weight(.medium))
                                }
                                .foregroundStyle(isActive ? Theme.coolStart : .primary)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4.5)
                                .liquidGlassCapsule(tint: isActive ? Theme.coolStart.opacity(0.20) : nil, interactive: true)
                                .contentShape(Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }

                    HStack(spacing: 8) {
                        TextField(namePlaceholder(for: newEndpointKind), text: $newEndpointName)
                            .textFieldStyle(.roundedBorder)

                        Picker("Type", selection: $newEndpointKind) {
                            ForEach(CustomRemoteEndpoint.Kind.allCases, id: \.self) { kind in
                                Text(Formatters.endpointKindTitle(kind)).tag(kind)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 175)
                    }

                    HStack(spacing: 8) {
                        TextField(urlPlaceholder(for: newEndpointKind), text: $newEndpointURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.callout.monospaced())
                            .onChange(of: newEndpointURL) { _, newValue in
                                probeResults.removeValue(forKey: "draft-new")
                                validateDraftURLPreview(newValue)
                            }

                        testButton(
                            key: "draft-new",
                            disabled: newEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                        ) {
                            await runProbe(
                                key: "draft-new",
                                rawURL: newEndpointURL,
                                kind: newEndpointKind
                            )
                        }

                        Button("Add") {
                            addCustomEndpoint()
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(newEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Text(helperDescription(for: newEndpointKind))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let probe = probeResults["draft-new"] {
                        probeBadge(probe)
                    } else if let validationFeedback {
                        switch validationFeedback {
                        case .success(let msg):
                            Label(msg, systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(Theme.color(for: .online))
                        case .error(let msg):
                            Label(msg, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(Theme.color(for: .offline))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func endpointRow(_ endpoint: Binding<CustomRemoteEndpoint>) -> some View {
        let item = endpoint.wrappedValue
        let probeKey = "endpoint-\(item.id.uuidString)"
        let liveHealth = liveHealthForEndpoint(item)

        VStack(alignment: .leading, spacing: 6) {
            if editingEndpointID == item.id {
                VStack(alignment: .leading, spacing: 6) {
                    HStack(spacing: 8) {
                        TextField("Name", text: $editName)
                            .textFieldStyle(.roundedBorder)
                        Picker("Kind", selection: $editKind) {
                            ForEach(CustomRemoteEndpoint.Kind.allCases, id: \.self) { kind in
                                Text(Formatters.endpointKindTitle(kind)).tag(kind)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 165)
                    }

                    HStack(spacing: 8) {
                        TextField("URL", text: $editURL)
                            .textFieldStyle(.roundedBorder)
                            .font(.caption.monospaced())
                        Button("Cancel") {
                            editingEndpointID = nil
                            editError = nil
                        }
                        Button("Update") {
                            commitEdit(for: item.id)
                        }
                        .buttonStyle(.borderedProminent)
                    }

                    if let editError {
                        Label(editError, systemImage: "exclamationmark.triangle.fill")
                            .font(.caption2)
                            .foregroundStyle(Theme.color(for: .offline))
                    }
                }
            } else {
                HStack(spacing: 8) {
                    Toggle("", isOn: endpoint.enabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)

                    Circle()
                        .fill(item.enabled ? Theme.color(for: liveHealth) : Color.secondary.opacity(0.35))
                        .frame(width: 7, height: 7)

                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.name)
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(item.enabled ? .primary : .secondary)
                            Text(Formatters.endpointKindTitle(item.kind))
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(Color.primary.opacity(0.07))
                                )
                        }
                        Text(item.baseURL)
                            .font(.caption2.monospaced())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }

                    Spacer(minLength: 6)

                    testButton(key: probeKey, disabled: false) {
                        await runProbe(key: probeKey, rawURL: item.baseURL, kind: item.kind)
                    }

                    Button {
                        editingEndpointID = item.id
                        editName = item.name
                        editKind = item.kind
                        editURL = item.baseURL
                        editError = nil
                    } label: {
                        Image(systemName: "pencil")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("Edit Endpoint")

                    Button(role: .destructive) {
                        draft.customEndpoints.removeAll { $0.id == item.id }
                        probeResults.removeValue(forKey: probeKey)
                        viewModel.updateConfig(draft, triggerRefresh: true)
                        saveStatusMessage = "Removed \(item.name)"
                    } label: {
                        Image(systemName: "trash")
                            .font(.caption)
                    }
                    .buttonStyle(.borderless)
                    .help("Remove Endpoint")
                }

                if let probe = probeResults[probeKey] {
                    probeBadge(probe)
                        .padding(.leading, 44)
                }
            }
        }
        .padding(10)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.primary.opacity(0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.5)
        )
    }

    // MARK: - Sources & Privacy Pane

    private var sourcesPrivacyPane: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionCard(
                title: "Detected Local Runtimes",
                subtitle: "\(onlineLocalRuntimeCount) online · scanned on loopback (127.0.0.1)",
                icon: "bolt.horizontal.fill",
                accent: Theme.coolStart
            ) {
                let runtimes = viewModel.snapshot.local.runtimes
                if runtimes.isEmpty {
                    Text("No local runtimes probed yet. Click Refresh to scan Ollama (:11434), LM Studio (:1234), and MTPLX (:8000 / :8002).")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach(runtimes) { runtime in
                            HStack(spacing: 8) {
                                Circle()
                                    .fill(Theme.color(for: runtime.health))
                                    .frame(width: 7, height: 7)
                                VStack(alignment: .leading, spacing: 1) {
                                    Text(runtime.name)
                                        .font(.callout.weight(.medium))
                                    Text(runtime.endpoint)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                if !runtime.loadedModels.isEmpty {
                                    Text("\(runtime.loadedModels.count) loaded")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Theme.coolStart)
                                }
                                Text(Theme.label(for: runtime.health))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Theme.color(for: runtime.health))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(
                                        Capsule(style: .continuous)
                                            .fill(Theme.color(for: runtime.health).opacity(0.14))
                                    )
                            }
                            .padding(.vertical, 3)
                        }
                    }
                }
            }

            SectionCard(
                title: "Connected CLI Harnesses & Cloud Providers",
                subtitle: "Automatic read-only local discovery",
                icon: "link",
                accent: Color(red: 0.48, green: 0.42, blue: 0.96)
            ) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(Self.supportedHarnesses) { harness in
                        let status = harnessConnectionStatus(for: harness)
                        let style = Theme.vendorStyle(for: harness.providerKey)

                        HStack(spacing: 10) {
                            ZStack {
                                RoundedRectangle(cornerRadius: 7, style: .continuous)
                                    .fill(style.color.opacity(0.16))
                                Image(systemName: style.icon)
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(style.color)
                            }
                            .frame(width: 24, height: 24)

                            VStack(alignment: .leading, spacing: 1) {
                                Text(harness.name)
                                    .font(.callout.weight(.medium))
                                Text(harness.sourceNote)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }

                            Spacer(minLength: 6)

                            Text(status.label)
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(status.color)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2.5)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(status.color.opacity(0.14))
                                )
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            SectionCard(
                title: "Fail-Closed Security Guardrails",
                subtitle: "Enforced inside LLMMonitorCore AllowlistPolicy",
                icon: "lock.shield.fill",
                accent: Theme.color(for: .online)
            ) {
                VStack(alignment: .leading, spacing: 7) {
                    securityRow("Zero credential reads", detail: "Explicitly blocks .env, auth.json, .credentials.json, *.key, and *.pem files.")
                    securityRow("Allowlisted network only", detail: "Queries only loopback, approved API reachability hosts, and remote nodes you add.")
                    securityRow("SSRF & metadata protection", detail: "Rejects 169.254.169.254, metadata.google.internal, userinfo URLs, and non-HTTP schemes.")
                    securityRow("Zero analytics", detail: "All configuration and telemetry remain strictly local to your Mac.")
                }
            }

            SectionCard(
                title: "Configuration Storage",
                subtitle: "Portable JSON saved outside the app bundle",
                icon: "doc.text.fill",
                accent: Theme.coolStart
            ) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(viewModel.configFileURL.path)
                        .font(.caption.monospaced())
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(0.05))
                        )

                    HStack(spacing: 8) {
                        Button {
                            NSWorkspace.shared.activateFileViewerSelecting([viewModel.configFileURL])
                        } label: {
                            Label("Reveal in Finder", systemImage: "folder")
                        }

                        Button {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.setString(viewModel.configFileURL.path, forType: .string)
                            saveStatusMessage = "Copied config path"
                        } label: {
                            Label("Copy Path", systemImage: "doc.on.doc")
                        }

                        Spacer()

                        Button(role: .destructive) {
                            showResetConfirmation = true
                        } label: {
                            Label("Reset Defaults", systemImage: "arrow.counterclockwise")
                        }
                    }
                }
            }
        }
    }

    private func securityRow(_ title: String, detail: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "checkmark.seal.fill")
                .font(.caption)
                .foregroundStyle(Theme.color(for: .online))
                .padding(.top, 2)
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.callout.weight(.semibold))
                Text(detail)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    // MARK: - Helpers & Actions

    private func testButton(key: String, disabled: Bool, action: @escaping () async -> Void) -> some View {
        let isTesting = testingTargets.contains(key)
        return Button {
            Task { await action() }
        } label: {
            HStack(spacing: 4) {
                if isTesting {
                    ProgressView()
                        .controlSize(.small)
                        .scaleEffect(0.65)
                } else {
                    Image(systemName: "bolt.horizontal")
                        .font(.caption2.weight(.semibold))
                }
                Text(isTesting ? "Testing" : "Test")
                    .font(.caption.weight(.medium))
            }
            .frame(minWidth: 56)
        }
        .disabled(disabled || isTesting)
    }

    private func probeBadge(_ result: EndpointProbeResult) -> some View {
        HStack(spacing: 5) {
            Image(systemName: result.reachable ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                .font(.caption2)
            Text(result.summary)
                .font(.caption2.weight(.medium))
                .lineLimit(2)
        }
        .foregroundStyle(result.reachable ? Theme.color(for: .online) : Theme.color(for: .offline))
    }

    private func runProbe(key: String, rawURL: String, kind: CustomRemoteEndpoint.Kind) async {
        testingTargets.insert(key)
        defer { testingTargets.remove(key) }
        let result = await viewModel.testEndpointConnection(rawURL: rawURL, kind: kind)
        probeResults[key] = result
    }

    private func liveHealthForEndpoint(_ endpoint: CustomRemoteEndpoint) -> SourceHealth {
        if let probe = probeResults["endpoint-\(endpoint.id.uuidString)"] {
            return probe.reachable ? .online : .offline
        }
        let targetName = endpoint.name.lowercased()
        if let source = viewModel.snapshot.sources.first(where: {
            $0.scope == .remote && ($0.name.lowercased() == targetName || $0.name.lowercased().contains(targetName))
        }) {
            return source.health
        }
        return .unconfigured
    }

    private func harnessConnectionStatus(for harness: HarnessDescriptor) -> (label: String, color: Color) {
        let key = harness.providerKey.lowercased()
        if let provider = viewModel.snapshot.cloud.providers.first(where: {
            let pid = $0.id.lowercased()
            let dname = $0.displayName.lowercased()
            return pid.contains(key) || key.contains(pid) || dname.contains(key)
        }) {
            if !provider.quotas.isEmpty {
                return ("\(provider.quotas.count) quota\(provider.quotas.count == 1 ? "" : "s")", Theme.color(for: .online))
            }
            if provider.tokens24h > 0 || provider.requests24h > 0 {
                return ("Usage active", Theme.color(for: .online))
            }
            if provider.health == .online {
                return ("Reachable", Theme.coolStart)
            }
        }
        return ("Auto-detect", .secondary)
    }

    private func refreshLaunchAtLoginState() {
        let status = SMAppService.mainApp.status
        launchAtLogin = (status == .enabled)
        if status == .requiresApproval {
            launchAtLoginMessage = "Pending approval in System Settings > General > Login Items."
        } else {
            launchAtLoginMessage = nil
        }
    }

    private func setLaunchAtLogin(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
            refreshLaunchAtLoginState()
        } catch {
            launchAtLogin = (SMAppService.mainApp.status == .enabled)
            launchAtLoginMessage = "Install LLMMonitor.app in /Applications to enable Launch at Login."
        }
    }

    private func namePlaceholder(for kind: CustomRemoteEndpoint.Kind) -> String {
        switch kind {
        case .prometheusGPU: return "Name (e.g. Lab GPU Exporter)"
        case .fleetDashboard: return "Name (e.g. Primary Fleet)"
        case .vllm: return "Name (e.g. Lab vLLM)"
        case .ollama: return "Name (e.g. Lab Ollama)"
        case .gateway: return "Name (e.g. LiteLLM Gateway)"
        case .openAICompatible: return "Name (e.g. TabbyAPI / OpenAI Server)"
        case .hermesDashboard: return "Name (e.g. Agent Dashboard)"
        case .healthJSON: return "Name (e.g. Health Endpoint)"
        }
    }

    private func urlPlaceholder(for kind: CustomRemoteEndpoint.Kind) -> String {
        switch kind {
        case .prometheusGPU: return "http://host:9400/metrics"
        case .fleetDashboard: return "http://host:8765"
        case .vllm: return "http://host:8000"
        case .ollama: return "http://host:11434"
        case .gateway: return "http://host:4000"
        case .openAICompatible: return "http://host:5000"
        case .hermesDashboard: return "http://host:9119"
        case .healthJSON: return "http://host:8080/health"
        }
    }

    private func helperDescription(for kind: CustomRemoteEndpoint.Kind) -> String {
        switch kind {
        case .prometheusGPU:
            return "DCGM or nvidia_smi Prometheus exporter (e.g. http://host:9400/metrics) for per-GPU VRAM, temperature, power, and clock telemetry."
        case .fleetDashboard:
            return "Fleet Dashboard JSON service exposing /api/nodes, /api/overview, /api/usage, and /api/routing."
        case .vllm:
            return "vLLM server exposing /v1/models and Prometheus /metrics for KV cache utilization and active/waiting queues."
        case .ollama:
            return "Ollama server exposing /api/tags and /api/ps for loaded models and VRAM."
        case .gateway:
            return "LiteLLM or custom LLM Gateway exposing /v1/models, routing lanes, and /health."
        case .openAICompatible:
            return "TabbyAPI, ExLlama, llama.cpp, or any OpenAI-compatible server exposing /v1/models or /v1/model."
        case .hermesDashboard:
            return "Agent dashboard JSON health and activity endpoint."
        case .healthJSON:
            return "Generic JSON health endpoint for latency and reachability monitoring."
        }
    }

    private func validateDraftURLPreview(_ raw: String) {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            validationFeedback = nil
            return
        }
        guard let url = URL(string: trimmed) else {
            validationFeedback = .error("Enter a valid URL (e.g. \(urlPlaceholder(for: newEndpointKind))).")
            return
        }
        switch AllowlistPolicy.validateCustomEndpointURL(url) {
        case .success(let validURL):
            validationFeedback = .success("Valid URL: \(validURL.host ?? validURL.absoluteString)")
        case .failure(let error):
            validationFeedback = .error(error.localizedDescription)
        }
    }

    private func addCustomEndpoint() {
        let trimmedURL = newEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmedURL) else {
            validationFeedback = .error("Enter a valid URL (e.g. \(urlPlaceholder(for: newEndpointKind))).")
            return
        }

        switch AllowlistPolicy.validateCustomEndpointURL(parsed) {
        case .success(let validURL):
            let trimmedName = newEndpointName.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedName = trimmedName.isEmpty ? (validURL.host ?? "Custom Endpoint") : trimmedName
            let endpoint = CustomRemoteEndpoint(
                name: resolvedName,
                kind: newEndpointKind,
                baseURL: validURL.absoluteString,
                enabled: true
            )
            draft.customEndpoints.append(endpoint)
            viewModel.updateConfig(draft, triggerRefresh: true)
            newEndpointName = ""
            newEndpointURL = ""
            probeResults.removeValue(forKey: "draft-new")
            validationFeedback = .success("Connected \(resolvedName)")
            saveStatusMessage = "Added \(resolvedName)"
        case .failure(let error):
            validationFeedback = .error(error.localizedDescription)
        }
    }

    private func commitEdit(for id: UUID) {
        let trimmedURL = editURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parsed = URL(string: trimmedURL) else {
            editError = "Enter a valid http:// or https:// URL."
            return
        }
        switch AllowlistPolicy.validateCustomEndpointURL(parsed) {
        case .success(let validURL):
            guard let index = draft.customEndpoints.firstIndex(where: { $0.id == id }) else {
                editingEndpointID = nil
                return
            }
            let trimmedName = editName.trimmingCharacters(in: .whitespacesAndNewlines)
            draft.customEndpoints[index].name = trimmedName.isEmpty ? (validURL.host ?? "Remote Node") : trimmedName
            draft.customEndpoints[index].kind = editKind
            draft.customEndpoints[index].baseURL = validURL.absoluteString
            viewModel.updateConfig(draft, triggerRefresh: true)
            probeResults.removeValue(forKey: "endpoint-\(id.uuidString)")
            editingEndpointID = nil
            editError = nil
            saveStatusMessage = "Updated endpoint"
        case .failure(let error):
            editError = error.localizedDescription
        }
    }

    private func applyChanges() {
        let trimmedRate = electricityRateText.trimmingCharacters(in: .whitespacesAndNewlines)
        if let parsedRate = Double(trimmedRate), parsedRate.isFinite {
            draft.electricityRateCentsPerKWh = min(max(parsedRate, 0.0), 500.0)
        }
        electricityRateText = Self.formatRateInput(draft.electricityRateCentsPerKWh)

        let trimmedFleet = draft.fleetDashboardURL.trimmingCharacters(in: .whitespacesAndNewlines)
        if !trimmedFleet.isEmpty {
            guard let url = URL(string: trimmedFleet) else {
                saveStatusMessage = "Invalid Fleet Dashboard URL"
                return
            }
            if case .failure(let error) = AllowlistPolicy.validateCustomEndpointURL(url) {
                saveStatusMessage = error.localizedDescription
                return
            }
        }

        viewModel.updateConfig(draft, triggerRefresh: true)
        saveStatusMessage = "Saved & refreshing"
    }

    private static func formatRateInput(_ rate: Double) -> String {
        let clamped = rate.isFinite ? min(max(rate, 0.0), 500.0) : 16.84
        if clamped.rounded() == clamped {
            return String(format: "%.0f", clamped)
        }
        let formatted = String(format: "%.2f", clamped)
        return formatted.hasSuffix("0") ? String(formatted.dropLast()) : formatted
    }
}
