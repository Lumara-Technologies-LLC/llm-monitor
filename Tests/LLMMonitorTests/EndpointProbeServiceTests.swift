import Foundation
@testable import LLMMonitorCore
import os
import XCTest

final class EndpointProbeServiceTests: XCTestCase {
    private struct StubTransport: HTTPTransport {
        let responder: @Sendable (URL) throws -> HTTPResponseData

        func get(url: URL, timeout: TimeInterval) async throws -> HTTPResponseData {
            try responder(url)
        }

        func head(url: URL, timeout: TimeInterval) async throws -> HTTPResponseData {
            try responder(url)
        }
    }

    func testProbeBlocksMetadataSSRFWithoutCallingTransport() async {
        let called = OSAllocatedUnfairLock(initialState: false)
        let service = EndpointProbeService { _ in
            StubTransport { _ in
                called.withLock { $0 = true }
                return HTTPResponseData(statusCode: 200, data: Data(), latencyMs: 1)
            }
        }

        let result = await service.probe(rawURL: "http://169.254.169.254/latest/meta-data", kind: .healthJSON)
        XCTAssertFalse(result.reachable)
        XCTAssertNil(result.statusCode)
        XCTAssertFalse(called.withLock { $0 })
    }

    func testProbeDetectsDCGMPrometheusGPUs() async {
        let metrics = """
        # HELP DCGM_FI_DEV_GPU_UTIL GPU utilization
        DCGM_FI_DEV_GPU_UTIL{gpu="0",modelName="NVIDIA GeForce RTX 3090"} 42
        DCGM_FI_DEV_FB_USED{gpu="0",modelName="NVIDIA GeForce RTX 3090"} 12000
        DCGM_FI_DEV_FB_FREE{gpu="0",modelName="NVIDIA GeForce RTX 3090"} 12576
        DCGM_FI_DEV_GPU_UTIL{gpu="1",modelName="NVIDIA RTX A6000"} 18
        DCGM_FI_DEV_FB_USED{gpu="1",modelName="NVIDIA RTX A6000"} 24000
        DCGM_FI_DEV_FB_FREE{gpu="1",modelName="NVIDIA RTX A6000"} 25152
        """
        let service = EndpointProbeService { _ in
            StubTransport { url in
                XCTAssertEqual(url.path, "/metrics")
                return HTTPResponseData(statusCode: 200, data: Data(metrics.utf8), latencyMs: 14)
            }
        }

        let result = await service.probe(rawURL: "http://192.168.1.50:9400", kind: .prometheusGPU)
        XCTAssertTrue(result.reachable)
        XCTAssertEqual(result.statusCode, 200)
        XCTAssertTrue(result.summary.contains("2 GPUs detected"))
    }

    func testProbeFallsBackToTabbySingleModelEndpoint() async {
        let service = EndpointProbeService { _ in
            StubTransport { url in
                if url.path == "/v1/models" {
                    return HTTPResponseData(statusCode: 404, data: Data(), latencyMs: 5)
                }
                if url.path == "/v1/model" {
                    let payload = #"{"id":"qwen-32b-exl2"}"#
                    return HTTPResponseData(statusCode: 200, data: Data(payload.utf8), latencyMs: 11)
                }
                return HTTPResponseData(statusCode: 404, data: Data(), latencyMs: 5)
            }
        }

        let result = await service.probe(rawURL: "http://192.168.1.50:5000", kind: .openAICompatible)
        XCTAssertTrue(result.reachable)
        XCTAssertEqual(result.statusCode, 200)
        XCTAssertTrue(result.summary.contains("qwen-32b-exl2"))
    }

    func testProbeSummarizesFleetDashboardNodesAndGPUs() async {
        let payload = """
        {"nodes":[{"host":"lab-a","gpus":[{"index":0},{"index":1}]},{"host":"lab-b","gpus":[{"index":0}]}]}
        """
        let service = EndpointProbeService { _ in
            StubTransport { url in
                XCTAssertEqual(url.path, "/api/nodes")
                return HTTPResponseData(statusCode: 200, data: Data(payload.utf8), latencyMs: 19)
            }
        }

        let result = await service.probe(rawURL: "http://192.168.1.10:8765", kind: .fleetDashboard)
        XCTAssertTrue(result.reachable)
        XCTAssertTrue(result.summary.contains("2 nodes, 3 GPUs"))
    }

    func testProbeReportsAuthRequiredAsReachable() async {
        let service = EndpointProbeService { _ in
            StubTransport { _ in
                HTTPResponseData(statusCode: 401, data: Data(), latencyMs: 7)
            }
        }

        let result = await service.probe(rawURL: "http://192.168.1.10:4000", kind: .gateway)
        XCTAssertTrue(result.reachable)
        XCTAssertEqual(result.statusCode, 401)
        XCTAssertTrue(result.summary.contains("auth required"))
    }
}
