import Foundation

public struct MonitorAlert: Sendable, Equatable, Identifiable {
    public enum Kind: String, Sendable, Equatable {
        case quotaReset
        case quotaWarning
        case quotaExhausted
        case gpuThermal
    }

    public let id: String
    public let kind: Kind
    public let title: String
    public let body: String
    public let createdAt: Date

    public init(
        id: String,
        kind: Kind,
        title: String,
        body: String,
        createdAt: Date
    ) {
        self.id = id
        self.kind = kind
        self.title = title
        self.body = body
        self.createdAt = createdAt
    }
}

public actor AlertEngine {
    private struct QuotaObservation: Sendable {
        var usedFraction: Double?
        var status: QuotaStatus
    }

    private let cooldownSeconds: TimeInterval
    private var hasBaseline: Bool = false
    private var previousQuotas: [String: QuotaObservation] = [:]
    private var previousRemoteMaxTempC: Double = 0
    private var previousLocalThermal: ThermalLevel = .unknown
    private var lastFiredAt: [String: Date] = [:]

    public init(cooldownSeconds: TimeInterval = 1800) {
        self.cooldownSeconds = max(0, cooldownSeconds.isFinite ? cooldownSeconds : 1800)
    }

    public func evaluate(
        snapshot: TelemetrySnapshot,
        config: AppConfig,
        now: Date = Date()
    ) -> [MonitorAlert] {
        if !hasBaseline {
            seedBaseline(from: snapshot)
            hasBaseline = true
            return []
        }

        var alerts: [MonitorAlert] = []

        // Evaluate quotas and keep baseline state current
        for provider in snapshot.cloud.providers {
            let trimmedProviderName = provider.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
            for quota in provider.quotas {
                let key = quota.id
                let currentUsed = quota.usedFraction.flatMap { $0.isFinite ? $0 : nil }
                let providerName = trimmedProviderName.isEmpty ? quota.provider : trimmedProviderName

                if config.enableQuotaAlerts, let prev = previousQuotas[key] {
                    let prevHighOrExhausted = (prev.usedFraction ?? 0) >= 0.50 || prev.status == .exhausted

                    if prevHighOrExhausted,
                       let used = currentUsed,
                       used <= 0.10,
                       quota.status != .exhausted {
                        if let alert = makeAlertIfCooledDown(
                            cooldownKey: "\(MonitorAlert.Kind.quotaReset.rawValue):\(key)",
                            kind: .quotaReset,
                            title: "\(providerName) quota reset",
                            body: "\(quota.label) is back to ~100% left.",
                            now: now
                        ) {
                            alerts.append(alert)
                        }
                    } else if prev.status != .exhausted && quota.status == .exhausted {
                        if let alert = makeAlertIfCooledDown(
                            cooldownKey: "\(MonitorAlert.Kind.quotaExhausted.rawValue):\(key)",
                            kind: .quotaExhausted,
                            title: "\(providerName) limit reached",
                            body: "\(quota.label) hit 100%.",
                            now: now
                        ) {
                            alerts.append(alert)
                        }
                    } else if let prevUsed = prev.usedFraction,
                              prevUsed < 0.80,
                              let used = currentUsed,
                              used >= 0.80,
                              quota.status != .exhausted {
                        let clamped = min(max(used, 0), 1)
                        let usedPct = Int((clamped * 100.0).rounded())
                        let remainingPct = Int(((1.0 - clamped) * 100.0).rounded())
                        if let alert = makeAlertIfCooledDown(
                            cooldownKey: "\(MonitorAlert.Kind.quotaWarning.rawValue):\(key)",
                            kind: .quotaWarning,
                            title: "\(providerName) quota at \(usedPct)%",
                            body: "\(quota.label) has \(remainingPct)% remaining.",
                            now: now
                        ) {
                            alerts.append(alert)
                        }
                    }
                }

                previousQuotas[key] = QuotaObservation(
                    usedFraction: currentUsed,
                    status: quota.status
                )
            }
        }

        // Evaluate thermal alerts and keep baseline state current
        let currentRemoteMaxTemp = snapshot.remote.maxTempC.isFinite ? snapshot.remote.maxTempC : 0
        if config.enableThermalAlerts,
           previousRemoteMaxTempC < 82.0,
           currentRemoteMaxTemp >= 82.0 {
            if let alert = makeAlertIfCooledDown(
                cooldownKey: "\(MonitorAlert.Kind.gpuThermal.rawValue):remote",
                kind: .gpuThermal,
                title: "Remote GPU running hot",
                body: "Peak fleet temperature reached \(Int(currentRemoteMaxTemp.rounded()))°C.",
                now: now
            ) {
                alerts.append(alert)
            }
        }
        previousRemoteMaxTempC = currentRemoteMaxTemp

        let currentLocalThermal = snapshot.local.gpu.thermalState
        if config.enableThermalAlerts,
           previousLocalThermal != .critical,
           currentLocalThermal == .critical {
            if let alert = makeAlertIfCooledDown(
                cooldownKey: "\(MonitorAlert.Kind.gpuThermal.rawValue):local",
                kind: .gpuThermal,
                title: "Mac thermal state critical",
                body: "Apple Silicon thermal pressure is critical.",
                now: now
            ) {
                alerts.append(alert)
            }
        }
        previousLocalThermal = currentLocalThermal

        return alerts
    }

    private func seedBaseline(from snapshot: TelemetrySnapshot) {
        previousQuotas = [:]
        for provider in snapshot.cloud.providers {
            for quota in provider.quotas {
                let finiteUsed = quota.usedFraction.flatMap { $0.isFinite ? $0 : nil }
                previousQuotas[quota.id] = QuotaObservation(
                    usedFraction: finiteUsed,
                    status: quota.status
                )
            }
        }
        previousRemoteMaxTempC = snapshot.remote.maxTempC.isFinite ? snapshot.remote.maxTempC : 0
        previousLocalThermal = snapshot.local.gpu.thermalState
    }

    private func makeAlertIfCooledDown(
        cooldownKey: String,
        kind: MonitorAlert.Kind,
        title: String,
        body: String,
        now: Date
    ) -> MonitorAlert? {
        if let lastFired = lastFiredAt[cooldownKey],
           now.timeIntervalSince(lastFired) < cooldownSeconds {
            return nil
        }
        lastFiredAt[cooldownKey] = now
        return MonitorAlert(
            id: "\(cooldownKey):\(Int(now.timeIntervalSince1970))",
            kind: kind,
            title: title,
            body: body,
            createdAt: now
        )
    }
}
