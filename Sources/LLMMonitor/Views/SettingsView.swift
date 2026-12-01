import LLMMonitorCore
import SwiftUI

struct SettingsView: View {
    @Bindable var viewModel: MonitorViewModel

    @State private var draft: AppConfig
    @State private var newEndpointName: String = ""
    @State private var newEndpointKind: CustomRemoteEndpoint.Kind = .openAICompatible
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
                    viewModel.updateConfig(draft)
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
        .frame(width: 540, height: 620)
        .onAppear {
            draft = viewModel.config
            saveStatusMessage = nil
        }
        .onChange(of: viewModel.config) { _, newValue in
            draft = newValue
        }
    }

    private var pollingSection: some View {
        SectionCard(title: "Polling & Timeouts") {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("Poll Interval")
                        .font(.callout)
                    Spacer()
                    Text("\(Int(draft.pollIntervalSeconds.rounded()))s")
                        .font(.callout.monospacedDigit().weight(.medium))
                }
                Slider(value: $draft.pollIntervalSeconds, in: 3...120, step: 1)

                HStack {
                    Text("Request Timeout")
                        .font(.callout)
                    Spacer()
                    Text(String(format: "%.1fs", draft.requestTimeoutSeconds))
                        .font(.callout.monospacedDigit().weight(.medium))
                }
                Slider(value: $draft.requestTimeoutSeconds, in: 1...15, step: 0.5)
            }
        }
    }

    private var scopesSection: some View {
        SectionCard(title: "Monitoring Scopes") {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Local Apple Silicon GPU (IOKit)", isOn: $draft.enableLocalGPU)
                Toggle("Local LLM Runtimes (Ollama, MTPLX, LM Studio)", isOn: $draft.enableLocalRuntimes)
                Toggle("Remote GPU Fleet & Direct Nodes", isOn: $draft.enableRemoteFleet)
                Toggle("Cloud Usage & Local AI Tool Telemetry", isOn: $draft.enableCloudUsage)
                Toggle("Passive Cloud API Reachability Probes (No Keys)", isOn: $draft.enableCloudReachabilityProbe)
                    .disabled(!draft.enableCloudUsage)
            }
            .font(.callout)
        }
    }

    private var floatingWidgetSection: some View {
        SectionCard(title: "Floating Widget") {
            VStack(alignment: .leading, spacing: 6) {
                Toggle("Show Floating Widget on Launch", isOn: $draft.showFloatingWidgetOnLaunch)
                Toggle("Compact 3-Row Mode", isOn: $draft.floatingWidgetCompact)
                Toggle("Currently Visible", isOn: $viewModel.isFloatingWidgetVisible)
            }
            .font(.callout)
        }
    }

    private var builtInEndpointsSection: some View {
        SectionCard(title: "Primary Fleet Dashboard (Optional)") {
            VStack(alignment: .leading, spacing: 8) {
                endpointField(label: "Fleet Dashboard", placeholder: "http://192.168.1.10:8765", text: $draft.fleetDashboardURL)
                Text("Optional JSON overview endpoint exposing /api/overview, /api/usage, /api/routing, and /api/nodes.")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var customEndpointsSection: some View {
        SectionCard(
            title: "Custom Remote Endpoints",
            subtitle: "\(draft.customEndpoints.count) configured"
        ) {
            VStack(alignment: .leading, spacing: 8) {
                if draft.customEndpoints.isEmpty {
                    Text("No custom endpoints added.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach($draft.customEndpoints) { $endpoint in
                        HStack(spacing: 8) {
                            Toggle("", isOn: $endpoint.enabled)
                                .labelsHidden()
                            VStack(alignment: .leading, spacing: 1) {
                                HStack(spacing: 6) {
                                    Text(endpoint.name)
                                        .font(.callout.weight(.medium))
                                    Text(Formatters.endpointKindTitle(endpoint.kind))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .padding(.horizontal, 5)
                                        .padding(.vertical, 1)
                                        .background(RoundedRectangle(cornerRadius: 4).fill(Color.primary.opacity(0.06)))
                                }
                                Text(endpoint.baseURL)
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                draft.customEndpoints.removeAll { $0.id == endpoint.id }
                                viewModel.updateConfig(draft)
                            } label: {
                                Image(systemName: "trash")
                                    .font(.caption)
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }

                Divider().opacity(0.4)

                VStack(alignment: .leading, spacing: 6) {
                    Text("Add Custom Endpoint")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    HStack(spacing: 8) {
                        TextField("Name (e.g. Lab vLLM)", text: $newEndpointName)
                            .textFieldStyle(.roundedBorder)
                        Picker("Kind", selection: $newEndpointKind) {
                            ForEach(CustomRemoteEndpoint.Kind.allCases, id: \.self) { kind in
                                Text(Formatters.endpointKindTitle(kind)).tag(kind)
                            }
                        }
                        .labelsHidden()
                        .frame(width: 155)
                    }

                    HStack(spacing: 8) {
                        TextField("http://100.x.x.x:8000", text: $newEndpointURL)
                            .textFieldStyle(.roundedBorder)
                            .onChange(of: newEndpointURL) { _, newValue in
                                validateDraftURLPreview(newValue)
                            }
                        Button("Add") {
                            addCustomEndpoint()
                        }
                        .disabled(newEndpointURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }

                    if let validationFeedback {
                        switch validationFeedback {
                        case .success(let msg):
                            Label(msg, systemImage: "checkmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(.green)
                        case .error(let msg):
                            Label(msg, systemImage: "exclamationmark.triangle.fill")
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                    }
                }
            }
        }
    }

    private func endpointField(label: String, placeholder: String = "http://...", text: Binding<String>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.caption)
                .foregroundStyle(.secondary)
                .frame(width: 115, alignment: .leading)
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
            validationFeedback = .error("Enter a valid URL (e.g. http://100.x.x.x:8000).")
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
            validationFeedback = .error("Enter a valid URL (e.g. http://100.x.x.x:8000).")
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
            viewModel.updateConfig(draft)
            newEndpointName = ""
            newEndpointURL = ""
            validationFeedback = .success("Added \(resolvedName)")
            saveStatusMessage = "Saved custom endpoint"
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

        viewModel.updateConfig(draft)
        saveStatusMessage = "Saved"
    }
}
