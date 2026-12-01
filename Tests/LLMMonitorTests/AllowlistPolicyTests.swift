import Foundation
import XCTest
@testable import LLMMonitorCore

final class AllowlistPolicyTests: XCTestCase {
    func testAutoDiscoveryAllowsLoopbackCloudAPIsAndConfiguredHosts() throws {
        let allowedURLs = [
            "http://127.0.0.1:11434/api/ps",
            "http://localhost:8000/v1/models",
            "http://[::1]:8645/v1/models",
            "https://api.anthropic.com/v1/messages",
            "https://api.openai.com/v1/models",
            "https://api.deepseek.com/v1/models",
            "https://api.x.ai/v1/models",
            "https://generativelanguage.googleapis.com",
            "https://opencode.ai"
        ]

        for raw in allowedURLs {
            let url = try XCTUnwrap(URL(string: raw), "Invalid URL fixture: \(raw)")
            XCTAssertTrue(
                AllowlistPolicy.isAllowedAutoDiscoveryURL(url),
                "Expected allowlisted URL to pass: \(raw)"
            )
        }

        let extraHostURL = try XCTUnwrap(URL(string: "http://gpu-node-1.example.internal:8081/v1/models"))
        XCTAssertFalse(AllowlistPolicy.isAllowedAutoDiscoveryURL(extraHostURL))
        XCTAssertTrue(
            AllowlistPolicy.isAllowedAutoDiscoveryURL(
                extraHostURL,
                additionalAllowedHosts: ["gpu-node-1.example.internal"]
            )
        )
    }

    func testAutoDiscoveryRejectsUnapprovedHostsSchemesAndUserinfo() throws {
        let rejectedURLs = [
            "http://100.64.0.99:8000/v1/models",
            "https://unknown.example.internal/v1/models",
            "https://example.com/v1/models",
            "http://169.254.169.254/latest/meta-data",
            "ftp://127.0.0.1:8000/v1/models",
            "file:///etc/passwd",
            "http://user:pass@127.0.0.1:8000/v1/models",
            "http://token@gpu-node-1.example.internal:8081/v1/models"
        ]

        for raw in rejectedURLs {
            let url = try XCTUnwrap(URL(string: raw), "Invalid URL fixture: \(raw)")
            XCTAssertFalse(
                AllowlistPolicy.isAllowedAutoDiscoveryURL(url),
                "Expected non-allowlisted URL to be rejected: \(raw)"
            )
        }
    }

    func testValidateCustomEndpointURL() throws {
        let validHTTP = try XCTUnwrap(URL(string: "http://192.168.1.50:8080/v1"))
        let validHTTPS = try XCTUnwrap(URL(string: "https://llm.internal.example:8443/health"))
        XCTAssertEqual(AllowlistPolicy.validateCustomEndpointURL(validHTTP), .success(validHTTP))
        XCTAssertEqual(AllowlistPolicy.validateCustomEndpointURL(validHTTPS), .success(validHTTPS))

        let badScheme = try XCTUnwrap(URL(string: "ftp://192.168.1.50:21/models"))
        XCTAssertEqual(AllowlistPolicy.validateCustomEndpointURL(badScheme), .failure(.invalidScheme))

        let missingHost = try XCTUnwrap(URL(string: "http:///v1/models"))
        XCTAssertEqual(AllowlistPolicy.validateCustomEndpointURL(missingHost), .failure(.missingHost))

        let embeddedCreds = try XCTUnwrap(URL(string: "http://user:pass@192.168.1.50:8080/v1"))
        XCTAssertEqual(
            AllowlistPolicy.validateCustomEndpointURL(embeddedCreds),
            .failure(.embeddedCredentialsNotAllowed)
        )

        let invalidPort = try XCTUnwrap(URL(string: "http://192.168.1.50:0/v1"))
        XCTAssertEqual(AllowlistPolicy.validateCustomEndpointURL(invalidPort), .failure(.invalidPort))

        let metadataURL = try XCTUnwrap(URL(string: "http://169.254.169.254/latest/meta-data"))
        XCTAssertEqual(
            AllowlistPolicy.validateCustomEndpointURL(metadataURL),
            .failure(.blockedMetadataAddress)
        )

        let linkLocalV6 = try XCTUnwrap(URL(string: "http://[fe80::1]:8080/health"))
        XCTAssertEqual(
            AllowlistPolicy.validateCustomEndpointURL(linkLocalV6),
            .failure(.blockedMetadataAddress)
        )
    }

    func testIsRequestAllowedGateWithCustomHosts() throws {
        let customURL = try XCTUnwrap(URL(string: "http://192.168.1.50:8080/v1/models"))
        XCTAssertFalse(AllowlistPolicy.isRequestAllowed(customURL, customAllowedHosts: []))
        XCTAssertTrue(AllowlistPolicy.isRequestAllowed(customURL, customAllowedHosts: ["192.168.1.50"]))

        let metadataURL = try XCTUnwrap(URL(string: "http://169.254.169.254/latest/meta-data"))
        XCTAssertFalse(AllowlistPolicy.isRequestAllowed(metadataURL, customAllowedHosts: ["169.254.169.254"]))
    }

    func testIsAllowedFilePathRejectsSecretsAndVaultPathsAndAcceptsTelemetryRoots() {
        let root = "/mock-home"
        let roots = [root]

        let forbiddenPaths = [
            "\(root)/.env",
            "\(root)/.config/.env.production",
            "\(root)/.omp/agent/auth.json",
            "\(root)/.claude/.credentials.json",
            "\(root)/.claude/.anthropic_oauth.json",
            "\(root)/.mtplx/api-key",
            "\(root)/certs/server.key",
            "\(root)/certs/ca.pem",
            "\(root)/vaults/note.md",
            "\(root)/docs/vaults/daily.md"
        ]

        for path in forbiddenPaths {
            XCTAssertFalse(
                AllowlistPolicy.isAllowedFilePath(path, allowedRoots: roots),
                "Expected forbidden path to be rejected: \(path)"
            )
        }

        let allowedPaths = [
            "\(root)/.omp/agent/agent.db",
            "\(root)/.omp/agent/claude-bridge/usage.json",
            "\(root)/.claude/projects/demo/session.jsonl",
            "\(root)/.codex/sessions/2026/12/01/rollout-1.jsonl",
            "\(root)/.hermes/state.db",
            "\(root)/.local/share/opencode/opencode.db",
            "\(root)/.local/state/ds-worker/run-1.json",
            "\(root)/.mtplx/logs/request-log-8000.jsonl",
            "\(root)/.config/fleet-models/models.json",
            "\(root)/.config/opencode/opencode.json"
        ]

        for path in allowedPaths {
            XCTAssertTrue(
                AllowlistPolicy.isAllowedFilePath(path, allowedRoots: roots),
                "Expected telemetry path inside root to be allowed: \(path)"
            )
        }

        XCTAssertFalse(
            AllowlistPolicy.isAllowedFilePath("/elsewhere/agent.db", allowedRoots: roots)
        )
    }

    func testConfigDiscoveryParsesDeduplicatesAndFiltersUnapprovedURLs() {
        let home = "/mock-home"
        let fs = MockFileSystemReading()

        fs.addTextFile(
            atPath: "\(home)/.config/fleet-models/models.json",
            content: """
            {
              "providers": {
                "primary-gateway": {
                  "baseUrl": "http://192.0.2.10:8081/v1"
                },
                "local-8645": {
                  "baseUrl": "http://127.0.0.1:8645/v1"
                },
                "workstation": {
                  "baseUrl": "http://workstation.example.internal:8445/v1"
                },
                "unapproved-ip": {
                  "baseUrl": "http://100.64.0.99:8000/v1"
                },
                "unapproved-host": {
                  "baseUrl": "https://unknown.example.internal/v1"
                },
                "with-creds": {
                  "baseUrl": "http://user:pass@127.0.0.1:8080/v1"
                },
                "bad-scheme": {
                  "baseUrl": "ftp://127.0.0.1:8000"
                }
              }
            }
            """
        )

        fs.addTextFile(
            atPath: "\(home)/.config/opencode/opencode.json",
            content: """
            {
              "provider": {
                "local-dup": {
                  "options": {
                    "baseURL": "http://localhost:8645/v1"
                  }
                },
                "agent-gw": {
                  "options": {
                    "baseURL": "http://agent-node.example.internal:9450/v1"
                  }
                },
                "anthropic": {
                  "options": {
                    "baseURL": "https://api.anthropic.com"
                  }
                }
              }
            }
            """
        )

        let discovery = ConfigDiscovery(fileSystem: fs, homeDirectory: home)
        let discovered = discovery.discover(
            excludingCanonicalKeys: ["192.0.2.10:8081"],
            additionalAllowedHosts: [
                "192.0.2.10",
                "workstation.example.internal",
                "agent-node.example.internal"
            ]
        )

        XCTAssertEqual(discovered.localOpenAIBaseURLs.map(\.absoluteString), ["http://127.0.0.1:8645/v1"])
        XCTAssertEqual(
            discovered.remoteOpenAIBaseURLs.map(\.absoluteString),
            [
                "http://workstation.example.internal:8445/v1",
                "http://agent-node.example.internal:9450/v1"
            ]
        )
        XCTAssertEqual(discovered.cloudBaseURLs.map(\.absoluteString), ["https://api.anthropic.com"])
    }

    func testNonFiniteAppConfigAndMetadataBypassHostRejection() throws {
        let nonFinite = AppConfig(
            pollIntervalSeconds: .nan,
            requestTimeoutSeconds: .infinity
        )
        XCTAssertEqual(nonFinite.pollIntervalSeconds, 10.0)
        XCTAssertEqual(nonFinite.requestTimeoutSeconds, 3.0)

        var mutated = AppConfig.default
        mutated.pollIntervalSeconds = -.infinity
        mutated.requestTimeoutSeconds = .nan
        let reclamped = mutated.clamped()
        XCTAssertEqual(reclamped.pollIntervalSeconds, 10.0)
        XCTAssertEqual(reclamped.requestTimeoutSeconds, 3.0)

        let bypassURLs = [
            "http://[::ffff:169.254.169.254]/latest/meta-data",
            "http://[::ffff:a9fe:a9fe]/latest/meta-data",
            "http://0xa9fea9fe/latest/meta-data",
            "http://2852039166/latest/meta-data",
            "http://0251.0376.0251.0376/latest/meta-data"
        ]
        for raw in bypassURLs {
            let url = try XCTUnwrap(URL(string: raw), "Invalid URL fixture: \(raw)")
            XCTAssertEqual(
                AllowlistPolicy.validateCustomEndpointURL(url),
                .failure(.blockedMetadataAddress),
                "Expected metadata bypass URL to be rejected: \(raw)"
            )
        }
    }
}
