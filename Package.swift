// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "LLMMonitor",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "LLMMonitorCore",
            targets: ["LLMMonitorCore"]
        ),
        .executable(
            name: "LLMMonitor",
            targets: ["LLMMonitor"]
        )
    ],
    targets: [
        .target(
            name: "LLMMonitorCore",
            dependencies: [],
            linkerSettings: [
                .linkedFramework("IOKit"),
                .linkedLibrary("sqlite3")
            ]
        ),
        .executableTarget(
            name: "LLMMonitor",
            dependencies: ["LLMMonitorCore"]
        ),
        .testTarget(
            name: "LLMMonitorTests",
            dependencies: ["LLMMonitorCore"]
        )
    ]
)
