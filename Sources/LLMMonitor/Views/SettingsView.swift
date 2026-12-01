import LLMMonitorCore
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: MonitorViewModel

    @State private var draft: AppConfig
    @State private var newEndpointName: String = ""
    @State private var newEndpointKind: CustomRemoteEndpoint.Kind = .prometheusGPU
    @State private var newEndpointURL: String = ""
    @State private var validationFeedback: ValidationFeedback?
    @State private var saveStatusMessage: String?

    private enum ValidationFeedback {
        case success(String)
        case error(String)
    }

    init(viewModel: MonitorViewModel) {
        self.viewModel = viewModel
        self._draft = State(initialValue: viewModel.config)
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    pollingSection
                    scopesSection
                    floatingWidgetSection
                    builtInEndpointsSection
                    customEndpointsSection
                }
                .padding(16)
            }

            Divider()

            HStack(spacing: 10) {
                Button("Reset Defaults") {
                    draft = AppConfig.default
                    viewModel.updateConfig(draft, triggerRefresh: true)
                    validationFeedback = nil
                    saveStatusMessage = "Reset to defaults"
                }

                if let saveStatusMessage {
                    Text(saveStatusMessage)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                Spacer()

                Button("Save & Refresh") {
                    applyChanges()
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
        }
        .frame(minWidth: 520, idealWidth: 560, minHeight: 560, idealHeight: 660)
        .onAppear {
            draft = viewModel.config
            saveStatusMessage = nil
        }
        .onChange(of: viewModel.config) { _, newValue in
            draft = newValue
        }
    }

    private var pollingSection: some View {
        SectionCard(
            title: "Polling & Timeouts",
            subtitle: "Refresh cadence for local and remote collectors",
            icon: "timer",
            accent: Theme.coolStart
        ) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Poll Interval")
                        .font(.callout)
                    Spacer()
                    Text("\(Int(draft.pollIntervalSeconds.rounded()))s")
                        .font(.callout.monospacedDigit().weight(.semibold))
                }
                Slider(value: $draft.pollIntervalSeconds, in: 3...120, step: 1)

                HStack {
                    Text("Request Timeout")
                        .font(.callout)
                    Spacer()
                    Text(String(format: "%.1fs", draft.requestTimeoutSeconds))
                        .font(.callout.monospacedDigit().weight(.semibold))
                }
                Slider(value: $draft.requestTimeoutSeconds, in: 1...15, step: 0.5)
            }
        }
    }

    private var scopesSection: some View {
        SectionCard(
            title: "Monitoring Scopes",
            subtitle: "Choose which telemetry collectors run",
            icon: "checklist",
            accent: Theme.coolEnd
        ) {
            VStack(alignment: .leading, spacing: 7) {
                Toggle("Local Apple Silicon GPU (IOKit)", isOn: $draft.enableLocalGPU)
                Toggle("Local LLM Runtimes & Open AI Apps", isOn: $draft.enableLocalRuntimes)
                Toggle("Remote GPU Fleet, DCGM Exporters & Direct Nodes", isOn: $draft.enableRemoteFleet)
                Toggle("Cloud Usage & Model Limits Telemetry", isOn: $draft.enableCloudUsage)
                Toggle("Passive Cloud API Reachability Probes (No Keys)", isOn: $draft.enableCloudReachabilityProbe)
                    .disabled(!draft.enableCloudUsage)
            }
            .font(.callout)
        }
    }

    private var floatingWidgetSection: some View {
        SectionCard(
            title: "Floating HUD",
            subtitle: "Always-on-top translucent desktop widget",
            icon: "pip.fill",
            accent: Color(red: 0.48, green: 0.42, blue: 0.96)
        ) {
            VStack(alignment: .leading, spacing: 7) {
                Toggle("Show Floating HUD on Launch", isOn: $draft.showFloatingWidgetOnLaunch)
                Toggle("Compact 3-Row Mode", isOn: $draft.floatingWidgetCompact)
                Toggle("Currently Visible", isOn: $viewModel.isFloatingWidgetVisible)
            }
            .font(.callout)
        }
    }

    private var builtInEndpointsSection: some View {
        SectionCard(
            title: "Primary Fleet Dashboard (Optional)",
            subtitle: "Aggregated multi-host GPU & routing overview",
            icon: "server.rack",
            accent: Color(red: 0.46, green: 0.76, blue: 0.18)
        ) {
            VStack(alignment: .leading, spacing: 8) {
                endpointField(
                    label: "Fleet Dashboard",
                    placeholder: "http://192.168.1.10:8765",
                    text: $draft.fleetDashboardURL
                )
                Text("Optional JSON fleet overview endpoint exposing /api/overview, /api/usage, /api/routing, and /api/nodes. Leave empty if you only monitor direct DCGM exporters or vLLM/Ollama nodes below.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var customEndpointsSection: some View {
        SectionCard(
            title: "Remote Nodes & GPU Exporters",
            subtitle: "\(draft.customEndpoints.count) configured",
            icon: "network",
            accent: Theme.warmStart
        ) {
            VStack(alignment: .leading, spacing: 10) {
                if draft.customEndpoints.isEmpty {
                    Text("No custom nodes or GPU exporters added yet.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    VStack(alignment: .leading, spacing: 7) {
                        ForEach($draft.customEndpoints) { $endpoint in
                            HStack(spacing: 8) {
                                Toggle("", isOn: $endpoint.enabled)
                                    .labelsHidden()
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(endpoint.name)
                                            .font(.callout.weight(.semibold))
                                        Text(Formatters.endpointKindTitle(endpoint.kind))
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1.5)
                                            .background(
                                                Capsule(style: .continuous)
                                                    .fill(Color.primary.opacity(0.07))
                                            )
                                    }
                                    Text(endpoint.baseURL)
                                        .font(.caption2.monospaced())
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer()
                                Button(role: .destructive) {
                                    draft.customEndpoints.removeAll { $0.id == endpoint.id }
                                    viewModel.updateConfig(draft, triggerRefresh: true)
                                } label: {
                                    Image(systemName: "trash")
                                        .font(.caption)
                                }
                                .buttonStyle(.borderless)
                                .help("Remove Endpoint")
                            }
                            .padding(.vertical, 2)
                        }
                    }
                }

                Divider().opacity(0.4)

                VStack(alignment: .leading, spacing: 7) {
                    Text("Add Remote Endpoint")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField(namePlaceholder(for: newEndpointKind), text: $newEndpointName)
                            .textFieldStyle(.roundedBorder)
                        Picker("Kind", selection: $newEndpointKind) {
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
                                validateDraftURLPreview(newValue)
                            }
                        Button("Add") {
                            addCustomEndpoint()
                        }
                        .disabled(newEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    Text(helperDescription(for: newEndpointKind))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    if let validationFeedback {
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

    private func namePlaceholder(for kind: CustomRemoteEndpoint.Kind) -> String {
        switch kind {
        case .prometheusGPU: return "Name (e.g. Lab GPU Exporter)"
        case .fleetDashboard: return "Name (e.g. Primary Fleet)"
        case .vllm: return "Name (e.g. Lab vLLM)"
        case .ollama: return "Name (e.g. Lab Ollama)"
        case .gateway: return "Name (e.g. LLM Gateway)"
        case .openAICompatible: return "Name (e.g. Inference Server)"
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
        case .openAICompatible: return "http://host:8000"
        case .hermesDashboard: return "http://host:8080"
        case .healthJSON: return "http://host:8080/health"
        }
    }

    private func helperDescription(for kind: CustomRemoteEndpoint.Kind) -> String {
        switch kind {
        case .prometheusGPU:
            return "DCGM or Prometheus GPU exporter (e.g. http://host:9400/metrics) for per-GPU utilization, VRAM, temperature, power, and clock telemetry."
        case .fleetDashboard:
            return "Fleet Dashboard JSON service exposing /api/overview, /api/usage, /api/routing, and /api/nodes."
        case .vllm:
            return "vLLM server exposing /v1/models and Prometheus /metrics for KV cache utilization and active/waiting queues."
        case .ollama:
            return "Ollama server exposing /api/tags and /api/ps for loaded models and VRAM."
        case .gateway:
            return "LLM Gateway exposing routing lanes, active models, and health."
        case .openAICompatible:
            return "Any OpenAI-compatible inference server exposing /v1/models."
        case .hermesDashboard:
            return "Agent dashboard JSON health and activity endpoint."
        case .healthJSON:
            return "Generic JSON health endpoint for latency and reachability monitoring."
        }
    }

    private func endpointField(label: String, placeholder: String = "http://...", text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 110, alignment: .leading)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.caption.monospaced())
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
            validationFeedback = .success("Valid endpoint URL: \(validURL.host ?? validURL.absoluteString)")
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
            validationFeedback = .success("Added \(resolvedName)")
            saveStatusMessage = "Saved & refreshing"
        case .failure(let error):
            validationFeedback = .error(error.localizedDescription)
        }
    }

    private func applyChanges() {
        let builtInFields: [(String, String)] = [
            ("Fleet Dashboard", draft.fleetDashboardURL)
        ]

        for (label, raw) in builtInFields {
            let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty else { continue }
            guard let url = URL(string: trimmed) else {
                saveStatusMessage = "Invalid URL for \(label)"
                return
            }
            if case .failure(let error) = AllowlistPolicy.validateCustomEndpointURL(url) {
                saveStatusMessage = "\(label): \(error.localizedDescription)"
                return
            }
        }

        viewModel.updateConfig(draft, triggerRefresh: true)
        saveStatusMessage = "Saved & refreshing"
    }
}
