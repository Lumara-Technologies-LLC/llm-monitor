import Foundation
import XCTest
@testable import LLMMonitorCore

final class SignatureFeaturesTests: XCTestCase {

    // MARK: - QuotaPaceAnalyzer

    func testQuotaPaceWindowInference() {
        let cases: [(window: String, label: String, limitId: String, expected: TimeInterval?)] = [
            ("5h", "Session", "five_hour", 5 * 3600),
            ("", "5-hour window", "primary", 5 * 3600),
            ("", "Session limit", "sess", 5 * 3600),
            ("24h", "Daily", "daily_cap", 24 * 3600),
            ("1d", "Today", "cap", 24 * 3600),
            ("7d", "Weekly", "seven_day", 7 * 24 * 3600),
            ("", "7-day rolling", "roll", 7 * 24 * 3600),
            ("30d", "Monthly", "billing_cycle", 30 * 24 * 3600),
            ("", "30-day plan", "plan", 30 * 24 * 3600),
            ("", "Custom credits", "credits_unknown", nil),
            ("15h", "Custom 15h", "custom_15h", nil)
        ]

        for entry in cases {
            let quota = CloudQuotaWindow(
                provider: "claude",
                limitId: entry.limitId,
                label: entry.label,
                windowLabel: entry.window,
                usedFraction: 0.25,
                status: .ok
            )
            XCTAssertEqual(
                QuotaPaceAnalyzer.inferWindowDurationSeconds(for: quota),
                entry.expected,
                "Unexpected duration for \(entry.window)/\(entry.label)/\(entry.limitId)"
            )
        }
    }

    func testQuotaPaceOnPaceBufferCalculation() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // 5h = 18,000s. 50% elapsed (2.5h remaining), 26% used -> delta = -0.24 -> +24% buffer
        let quota = CloudQuotaWindow(
            provider: "claude",
            limitId: "five_hour",
            label: "5-hour session",
            windowLabel: "5h",
            usedFraction: 0.26,
            status: .ok,
            resetsAt: now.addingTimeInterval(2.5 * 3600)
        )

        let analysis = QuotaPaceAnalyzer.analyze(quota, now: now)
        XCTAssertNotNil(analysis)
        XCTAssertEqual(analysis?.windowDurationSeconds, 18_000)
        XCTAssertEqual(analysis?.elapsedFraction ?? -1, 0.5, accuracy: 0.0001)
        XCTAssertEqual(analysis?.usedFraction ?? -1, 0.26, accuracy: 0.0001)
        XCTAssertEqual(analysis?.paceDelta ?? 0, -0.24, accuracy: 0.0001)
        XCTAssertEqual(analysis?.status, .onPace(bufferPct: 24))
        XCTAssertEqual(analysis?.shortLabel, "On pace · +24%")

        // Slight overshoot within 0.05 tolerance -> still On pace without +N%
        let nearPaceQuota = CloudQuotaWindow(
            provider: "claude",
            limitId: "five_hour",
            label: "5-hour session",
            windowLabel: "5h",
            usedFraction: 0.53,
            status: .ok,
            resetsAt: now.addingTimeInterval(2.5 * 3600)
        )
        let nearAnalysis = QuotaPaceAnalyzer.analyze(nearPaceQuota, now: now)
        XCTAssertEqual(nearAnalysis?.status, .onPace(bufferPct: 0))
        XCTAssertEqual(nearAnalysis?.shortLabel, "On pace")
    }

    func testQuotaPaceAheadOfPaceEarlyHitCalculation() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        // 5h = 18,000s. 2h elapsed (7,200s, 40%), 3h remaining (10,800s).
        // 60% used -> burn rate = 0.60 / 7200 = 1/12000 per sec.
        // Remaining 40% takes 0.40 * 12000 = 4,800s (1h 20m).
        // Early by 10,800 - 4,800 = 6,000s = 1h 40m.
        let quota = CloudQuotaWindow(
            provider: "codex",
            limitId: "five_hour",
            label: "Session",
            windowLabel: "5h",
            usedFraction: 0.60,
            status: .warning,
            resetsAt: now.addingTimeInterval(3 * 3600)
        )

        let analysis = QuotaPaceAnalyzer.analyze(quota, now: now)
        XCTAssertNotNil(analysis)
        if case let .aheadOfPace(earlySeconds) = analysis?.status {
            XCTAssertEqual(earlySeconds, 6_000, accuracy: 1.0)
        } else {
            XCTFail("Expected aheadOfPace status, got \(String(describing: analysis?.status))")
        }
        XCTAssertEqual(analysis?.shortLabel, "Hot · ~1h 40m early")
    }

    func testQuotaPaceExhaustedAndMissingReset() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let exhaustedByStatus = CloudQuotaWindow(
            provider: "claude",
            limitId: "five_hour",
            label: "Session",
            windowLabel: "5h",
            usedFraction: 1.0,
            status: .exhausted,
            resetsAt: now.addingTimeInterval(3600)
        )
        let exhaustedAnalysis = QuotaPaceAnalyzer.analyze(exhaustedByStatus, now: now)
        XCTAssertEqual(exhaustedAnalysis?.status, .exhausted)
        XCTAssertEqual(exhaustedAnalysis?.shortLabel, "Limit hit")

        let exhaustedByFraction = CloudQuotaWindow(
            provider: "claude",
            limitId: "five_hour",
            label: "Session",
            windowLabel: "5h",
            usedFraction: 0.996,
            status: .warning,
            resetsAt: now.addingTimeInterval(3600)
        )
        XCTAssertEqual(QuotaPaceAnalyzer.analyze(exhaustedByFraction, now: now)?.status, .exhausted)

        let missingReset = CloudQuotaWindow(
            provider: "claude",
            limitId: "five_hour",
            label: "Session",
            windowLabel: "5h",
            usedFraction: 0.3,
            status: .ok,
            resetsAt: nil
        )
        XCTAssertNil(QuotaPaceAnalyzer.analyze(missingReset, now: now))

        let unknownWindow = CloudQuotaWindow(
            provider: "custom",
            limitId: "mystery",
            label: "Mystery",
            windowLabel: "custom",
            usedFraction: 0.3,
            status: .ok,
            resetsAt: now.addingTimeInterval(3600)
        )
        XCTAssertNil(QuotaPaceAnalyzer.analyze(unknownWindow, now: now))

        let expiredReset = CloudQuotaWindow(
            provider: "claude",
            limitId: "five_hour",
            label: "Session",
            windowLabel: "5h",
            usedFraction: 0.3,
            status: .ok,
            resetsAt: now.addingTimeInterval(-60)
        )
        XCTAssertNil(QuotaPaceAnalyzer.analyze(expiredReset, now: now))
    }

    func testFormatShortDuration() {
        XCTAssertEqual(QuotaPaceAnalyzer.formatShortDuration(30), "<1m")
        XCTAssertEqual(QuotaPaceAnalyzer.formatShortDuration(900), "15m")
        XCTAssertEqual(QuotaPaceAnalyzer.formatShortDuration(4800), "1h 20m")
        XCTAssertEqual(QuotaPaceAnalyzer.formatShortDuration(7200), "2h")
        XCTAssertEqual(QuotaPaceAnalyzer.formatShortDuration(90_000), "1d 1h")
    }

    // MARK: - RouteAdvisor

    func testRouteAdvisorRankingAndTightQuotaPenalty() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        // Codex 5H: 92% left, on pace (+10 bonus -> score 102)
        let codexQuota = CloudQuotaWindow(
            provider: "codex",
            limitId: "five_hour",
            label: "Session",
            windowLabel: "5h",
            usedFraction: 0.08,
            status: .ok,
            resetsAt: now.addingTimeInterval(2.5 * 3600)
        )
        // Claude 5H: 28% left (72% used at 20% elapsed -> aheadOfPace -15 -> score 13, isTight = true)
        let claudeQuota = CloudQuotaWindow(
            provider: "anthropic",
            limitId: "five_hour",
            label: "Session",
            windowLabel: "5h",
            usedFraction: 0.72,
            status: .warning,
            resetsAt: now.addingTimeInterval(4.0 * 3600)
        )
        // Offline provider should be ignored
        let offlineProvider = CloudProviderSummary(
            id: "openai",
            displayName: "OpenAI",
            health: .offline,
            quotas: [
                CloudQuotaWindow(
                    provider: "openai",
                    limitId: "five_hour",
                    label: "Session",
                    windowLabel: "5h",
                    usedFraction: 0.01,
                    status: .ok,
                    resetsAt: now.addingTimeInterval(3 * 3600)
                )
            ]
        )

        let snapshot = TelemetrySnapshot(
            generatedAt: now,
            local: LocalTelemetry(
                gpu: LocalGPUStatus(
                    deviceUtilizationPct: 30,
                    memoryPressure: .nominal,
                    thermalState: .nominal,
                    available: true
                ),
                runtimes: [
                    LocalRuntimeStatus(
                        id: "ollama",
                        name: "Ollama",
                        endpoint: "http://127.0.0.1:11434",
                        health: .online,
                        loadedModels: [
                            LocalRuntimeModel(name: "qwen3:32b", runtime: "ollama", isLoaded: true)
                        ]
                    )
                ]
            ),
            remote: RemoteTelemetry(
                maxTempC: 68,
                activeModels: [
                    RemoteActiveModel(
                        host: "gpu-node-01",
                        service: "vllm",
                        model: "qwen3-32b",
                        port: 8000,
                        status: "online"
                    )
                ]
            ),
            cloud: CloudTelemetry(
                providers: [
                    CloudProviderSummary(id: "codex", displayName: "Codex", health: .online, quotas: [codexQuota]),
                    CloudProviderSummary(id: "claude", displayName: "Claude", health: .online, quotas: [claudeQuota]),
                    offlineProvider
                ]
            )
        )

        let summary = RouteAdvisor.recommend(from: snapshot, now: now)

        // Expected ranking:
        // 1. Codex 5H (score 102.0)
        // 2. Fleet · qwen3-32b (score 82.0)
        // 3. Ollama · qwen3:32b (score 78.0)
        // 4. Claude 5H (score 13.0, tight — dropped from top 3)
        XCTAssertEqual(summary.best?.kind, .cloudQuota)
        XCTAssertEqual(summary.best?.title, "Codex 5H")
        XCTAssertEqual(summary.best?.detail, "92% left · On pace")
        XCTAssertEqual(summary.best?.score ?? 0, 102.0, accuracy: 0.01)
        XCTAssertEqual(summary.best?.isTight, false)
        XCTAssertEqual(summary.headline, "Codex 5H (92% left · On pace)")

        XCTAssertEqual(summary.runnersUp.count, 2)
        XCTAssertEqual(summary.runnersUp[0].kind, .remoteFleet)
        XCTAssertEqual(summary.runnersUp[0].title, "Fleet · qwen3-32b")
        XCTAssertEqual(summary.runnersUp[0].detail, "Free · gpu-node-01")
        XCTAssertEqual(summary.runnersUp[0].score, 82.0)

        XCTAssertEqual(summary.runnersUp[1].kind, .localRuntime)
        XCTAssertEqual(summary.runnersUp[1].title, "Ollama · qwen3:32b")
        XCTAssertEqual(summary.runnersUp[1].detail, "Free · Local")
        XCTAssertEqual(summary.runnersUp[1].score, 78.0)

        // Now verify tight cloud quota directly when it's the only option
        let tightOnlySnapshot = TelemetrySnapshot(
            generatedAt: now,
            cloud: CloudTelemetry(
                providers: [
                    CloudProviderSummary(id: "claude", displayName: "Claude", health: .online, quotas: [claudeQuota])
                ]
            )
        )
        let tightSummary = RouteAdvisor.recommend(from: tightOnlySnapshot, now: now)
        XCTAssertEqual(tightSummary.best?.title, "Claude 5H")
        XCTAssertEqual(tightSummary.best?.detail, "28% left · Hot")
        XCTAssertEqual(tightSummary.best?.score ?? 0, 13.0, accuracy: 0.01)
        XCTAssertEqual(tightSummary.best?.isTight, true)
    }

    func testRouteAdvisorThermalAndStressPenaltiesAndSavingsEstimate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let snapshot = TelemetrySnapshot(
            generatedAt: now,
            local: LocalTelemetry(
                gpu: LocalGPUStatus(
                    deviceUtilizationPct: 92,
                    memoryPressure: .critical,
                    thermalState: .serious,
                    available: true
                ),
                runtimes: [
                    LocalRuntimeStatus(
                        id: "ollama",
                        name: "Ollama",
                        endpoint: "http://127.0.0.1:11434",
                        health: .online,
                        loadedModels: [
                            LocalRuntimeModel(name: "llama3", runtime: "ollama", isLoaded: true)
                        ]
                    )
                ]
            ),
            remote: RemoteTelemetry(
                maxTempC: 84,
                activeModels: [
                    RemoteActiveModel(
                        host: "gpu-hot",
                        service: "vllm",
                        model: "qwen3-72b",
                        port: 8000,
                        status: "running"
                    )
                ],
                inputTokens24h: 1_500_000,
                outputTokens24h: 500_000
            ),
            cloud: CloudTelemetry(
                modelBreakdown: [
                    // Non-cloud local tool usage: included in savings
                    CloudModelUsageSummary(
                        sourceTool: "opencode",
                        provider: "ollama",
                        model: "qwen3:32b",
                        isCloud: false,
                        inputTokens24h: 500_000,
                        outputTokens24h: 500_000
                    ),
                    // Cloud usage: excluded from savings
                    CloudModelUsageSummary(
                        sourceTool: "claude-code",
                        provider: "anthropic",
                        model: "claude-sonnet",
                        isCloud: true,
                        inputTokens24h: 10_000_000,
                        outputTokens24h: 5_000_000
                    )
                ]
            )
        )

        let summary = RouteAdvisor.recommend(from: snapshot, now: now)

        // Local stressed: 78 - 20 = 58; Remote hot: 55
        XCTAssertEqual(summary.best?.kind, .localRuntime)
        XCTAssertEqual(summary.best?.score, 58.0)
        XCTAssertEqual(summary.best?.isTight, true)
        XCTAssertEqual(summary.runnersUp.first?.kind, .remoteFleet)
        XCTAssertEqual(summary.runnersUp.first?.score, 55.0)
        XCTAssertEqual(summary.runnersUp.first?.isTight, true)

        // Total non-cloud + remote input = 2,000,000 -> $6.00
        // Total non-cloud + remote output = 1,000,000 -> $15.00
        // Total estimated savings = $21.00
        XCTAssertEqual(summary.estimatedLocalFleetSavingsUSD24h, 21.0, accuracy: 0.001)

        // Empty snapshot headline
        let emptySummary = RouteAdvisor.recommend(from: .empty, now: now)
        XCTAssertNil(emptySummary.best)
        XCTAssertTrue(emptySummary.runnersUp.isEmpty)
        XCTAssertEqual(emptySummary.headline, "All local & cloud routes idle")
    }

    // MARK: - AlertEngine

    func testAlertEngineSilentBaselineAndTransitions() async {
        let engine = AlertEngine(cooldownSeconds: 1800)
        let config = AppConfig(enableQuotaAlerts: true, enableThermalAlerts: true)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        func makeSnapshot(
            used: Double,
            status: QuotaStatus,
            remoteTempC: Double = 60,
            localThermal: ThermalLevel = .nominal
        ) -> TelemetrySnapshot {
            TelemetrySnapshot(
                generatedAt: t0,
                local: LocalTelemetry(
                    gpu: LocalGPUStatus(thermalState: localThermal, available: true)
                ),
                remote: RemoteTelemetry(maxTempC: remoteTempC),
                cloud: CloudTelemetry(
                    providers: [
                        CloudProviderSummary(
                            id: "claude",
                            displayName: "Claude",
                            health: .online,
                            quotas: [
                                CloudQuotaWindow(
                                    id: "claude:five_hour",
                                    provider: "claude",
                                    limitId: "five_hour",
                                    label: "5h Session",
                                    windowLabel: "5h",
                                    usedFraction: used,
                                    status: status
                                )
                            ]
                        )
                    ]
                )
            )
        }

        // 1. First snapshot seeds baseline silently (even if hot or high usage)
        let initialAlerts = await engine.evaluate(
            snapshot: makeSnapshot(used: 0.70, status: .ok, remoteTempC: 75, localThermal: .serious),
            config: config,
            now: t0
        )
        XCTAssertTrue(initialAlerts.isEmpty)

        // 2. Cross 80% warning threshold (0.70 -> 0.85)
        let warningAlerts = await engine.evaluate(
            snapshot: makeSnapshot(used: 0.85, status: .warning, remoteTempC: 78, localThermal: .serious),
            config: config,
            now: t0.addingTimeInterval(60)
        )
        XCTAssertEqual(warningAlerts.count, 1)
        XCTAssertEqual(warningAlerts[0].kind, .quotaWarning)
        XCTAssertEqual(warningAlerts[0].title, "Claude quota at 85%")
        XCTAssertEqual(warningAlerts[0].body, "5h Session has 15% remaining.")

        // 3. Cross to exhausted + remote GPU crosses 82C + local Mac becomes critical
        let criticalAlerts = await engine.evaluate(
            snapshot: makeSnapshot(used: 1.0, status: .exhausted, remoteTempC: 84, localThermal: .critical),
            config: config,
            now: t0.addingTimeInterval(120)
        )
        XCTAssertEqual(criticalAlerts.count, 3)
        XCTAssertTrue(criticalAlerts.contains { $0.kind == .quotaExhausted && $0.title == "Claude limit reached" })
        XCTAssertTrue(criticalAlerts.contains { $0.kind == .gpuThermal && $0.title == "Remote GPU running hot" && $0.body.contains("84°C") })
        XCTAssertTrue(criticalAlerts.contains { $0.kind == .gpuThermal && $0.title == "Mac thermal state critical" })

        // 4. Quota resets (exhausted / 1.0 -> 0.02 / ok)
        let resetAlerts = await engine.evaluate(
            snapshot: makeSnapshot(used: 0.02, status: .ok, remoteTempC: 65, localThermal: .nominal),
            config: config,
            now: t0.addingTimeInterval(180)
        )
        XCTAssertEqual(resetAlerts.count, 1)
        XCTAssertEqual(resetAlerts[0].kind, .quotaReset)
        XCTAssertEqual(resetAlerts[0].title, "Claude quota reset")
        XCTAssertEqual(resetAlerts[0].body, "5h Session is back to ~100% left.")
    }

    func testAlertEngineResetFromHighNonExhaustedFraction() async {
        let engine = AlertEngine(cooldownSeconds: 1800)
        let config = AppConfig()
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        let highSnap = TelemetrySnapshot(
            cloud: CloudTelemetry(
                providers: [
                    CloudProviderSummary(
                        id: "codex",
                        displayName: "Codex",
                        health: .online,
                        quotas: [
                            CloudQuotaWindow(
                                id: "codex:5h",
                                provider: "codex",
                                limitId: "5h",
                                label: "Session",
                                windowLabel: "5h",
                                usedFraction: 0.85,
                                status: .warning
                            )
                        ]
                    )
                ]
            )
        )
        let resetSnap = TelemetrySnapshot(
            cloud: CloudTelemetry(
                providers: [
                    CloudProviderSummary(
                        id: "codex",
                        displayName: "Codex",
                        health: .online,
                        quotas: [
                            CloudQuotaWindow(
                                id: "codex:5h",
                                provider: "codex",
                                limitId: "5h",
                                label: "Session",
                                windowLabel: "5h",
                                usedFraction: 0.02,
                                status: .ok
                            )
                        ]
                    )
                ]
            )
        )

        let first = await engine.evaluate(snapshot: highSnap, config: config, now: t0)
        XCTAssertTrue(first.isEmpty)

        let second = await engine.evaluate(snapshot: resetSnap, config: config, now: t0.addingTimeInterval(60))
        XCTAssertEqual(second.count, 1)
        XCTAssertEqual(second[0].kind, .quotaReset)
        XCTAssertEqual(second[0].title, "Codex quota reset")
    }

    func testAlertEngineCooldownSuppressionAndToggleDisabling() async {
        let engine = AlertEngine(cooldownSeconds: 600)
        let enabledConfig = AppConfig(enableQuotaAlerts: true, enableThermalAlerts: true)
        let disabledConfig = AppConfig(enableQuotaAlerts: false, enableThermalAlerts: false)
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)

        let coolSnap = TelemetrySnapshot(remote: RemoteTelemetry(maxTempC: 70))
        let hotSnap = TelemetrySnapshot(remote: RemoteTelemetry(maxTempC: 85))

        // Seed baseline
        let baseline = await engine.evaluate(snapshot: coolSnap, config: enabledConfig, now: t0)
        XCTAssertTrue(baseline.isEmpty)

        // First crossing fires
        let firstFire = await engine.evaluate(snapshot: hotSnap, config: enabledConfig, now: t0.addingTimeInterval(30))
        XCTAssertEqual(firstFire.count, 1)
        XCTAssertEqual(firstFire[0].kind, .gpuThermal)

        // Cool down, then heat back up within 600s cooldown -> suppressed
        _ = await engine.evaluate(snapshot: coolSnap, config: enabledConfig, now: t0.addingTimeInterval(120))
        let suppressed = await engine.evaluate(snapshot: hotSnap, config: enabledConfig, now: t0.addingTimeInterval(200))
        XCTAssertTrue(suppressed.isEmpty)

        // Cool down, then heat back up AFTER 600s cooldown -> fires again
        _ = await engine.evaluate(snapshot: coolSnap, config: enabledConfig, now: t0.addingTimeInterval(600))
        let refired = await engine.evaluate(snapshot: hotSnap, config: enabledConfig, now: t0.addingTimeInterval(650))
        XCTAssertEqual(refired.count, 1)

        // Verify disabled toggles suppress both quota and thermal alerts
        let engineDisabled = AlertEngine(cooldownSeconds: 0)
        let quotaLow = TelemetrySnapshot(
            local: LocalTelemetry(gpu: LocalGPUStatus(thermalState: .nominal, available: true)),
            remote: RemoteTelemetry(maxTempC: 60),
            cloud: CloudTelemetry(
                providers: [
                    CloudProviderSummary(
                        id: "claude",
                        displayName: "Claude",
                        health: .online,
                        quotas: [
                            CloudQuotaWindow(
                                id: "claude:5h",
                                provider: "claude",
                                limitId: "5h",
                                label: "Session",
                                windowLabel: "5h",
                                usedFraction: 0.40,
                                status: .ok
                            )
                        ]
                    )
                ]
            )
        )
        let quotaExhaustedHot = TelemetrySnapshot(
            local: LocalTelemetry(gpu: LocalGPUStatus(thermalState: .critical, available: true)),
            remote: RemoteTelemetry(maxTempC: 90),
            cloud: CloudTelemetry(
                providers: [
                    CloudProviderSummary(
                        id: "claude",
                        displayName: "Claude",
                        health: .online,
                        quotas: [
                            CloudQuotaWindow(
                                id: "claude:5h",
                                provider: "claude",
                                limitId: "5h",
                                label: "Session",
                                windowLabel: "5h",
                                usedFraction: 1.0,
                                status: .exhausted
                            )
                        ]
                    )
                ]
            )
        )

        _ = await engineDisabled.evaluate(snapshot: quotaLow, config: disabledConfig, now: t0)
        let noneEmitted = await engineDisabled.evaluate(snapshot: quotaExhaustedHot, config: disabledConfig, now: t0.addingTimeInterval(60))
        XCTAssertTrue(noneEmitted.isEmpty)
    }

    // MARK: - AppConfig Backward-Compatible Decoding

    func testAppConfigDecodesLegacyJSONWithoutAlertToggles() throws {
        let legacyJSON = """
        {
          "pollIntervalSeconds": 15,
          "requestTimeoutSeconds": 4,
          "enableLocalGPU": true,
          "enableLocalRuntimes": false,
          "enableRemoteFleet": true,
          "enableCloudUsage": true,
          "enableCloudReachabilityProbe": false,
          "showFloatingWidgetOnLaunch": false,
          "floatingWidgetCompact": true,
          "fleetDashboardURL": "http://192.0.2.10:8765",
          "customEndpoints": []
        }
        """

        let data = try XCTUnwrap(legacyJSON.data(using: .utf8))
        let decoded = try JSONDecoder().decode(AppConfig.self, from: data)

        XCTAssertEqual(decoded.pollIntervalSeconds, 15)
        XCTAssertEqual(decoded.requestTimeoutSeconds, 4)
        XCTAssertEqual(decoded.enableLocalGPU, true)
        XCTAssertEqual(decoded.enableLocalRuntimes, false)
        XCTAssertEqual(decoded.enableRemoteFleet, true)
        XCTAssertEqual(decoded.enableCloudUsage, true)
        XCTAssertEqual(decoded.enableCloudReachabilityProbe, false)
        XCTAssertEqual(decoded.showFloatingWidgetOnLaunch, false)
        XCTAssertEqual(decoded.floatingWidgetCompact, true)
        XCTAssertEqual(decoded.floatingWidgetClickThrough, true)
        XCTAssertEqual(decoded.fleetDashboardURL, "http://192.0.2.10:8765")
        XCTAssertTrue(decoded.enableQuotaAlerts)
        XCTAssertTrue(decoded.enableThermalAlerts)
        XCTAssertEqual(decoded.electricityRateCentsPerKWh, 16.84, accuracy: 0.001)

        // Round-trip when toggles and electricity rate are explicitly modified
        var modified = decoded
        modified.floatingWidgetClickThrough = false
        modified.enableQuotaAlerts = false
        modified.enableThermalAlerts = false
        modified.electricityRateCentsPerKWh = 21.5
        let encoded = try JSONEncoder().encode(modified)
        let roundTripped = try JSONDecoder().decode(AppConfig.self, from: encoded)
        XCTAssertFalse(roundTripped.floatingWidgetClickThrough)
        XCTAssertFalse(roundTripped.enableQuotaAlerts)
        XCTAssertFalse(roundTripped.enableThermalAlerts)
        XCTAssertEqual(roundTripped.electricityRateCentsPerKWh, 21.5, accuracy: 0.001)
    }

    func testPowerCostCalculatorAccuracy() {
        let est = PowerCostCalculator.estimate(watts: 410.0, centsPerKWh: 16.84)
        // 0.410 kW * $0.1684/kWh = $0.069044/hr -> $1.657056/day -> $49.71168/mo
        XCTAssertEqual(est.usdPerHour, 0.069044, accuracy: 0.0001)
        XCTAssertEqual(est.usdPerDay, 1.657056, accuracy: 0.001)
        XCTAssertEqual(est.usdPerMonth, 49.71168, accuracy: 0.01)
        XCTAssertEqual(PowerCostCalculator.formatHourly(est.usdPerHour), "$0.07/hr")
        XCTAssertEqual(PowerCostCalculator.formatDaily(est.usdPerDay), "$1.66/d")
        XCTAssertEqual(PowerCostCalculator.formatMonthly(est.usdPerMonth), "$50/mo")
    }
}
