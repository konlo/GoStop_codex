// swift-tools-version: 6.1
import PackageDescription

let package = Package(
    name: "GoStop",
    platforms: [
        .macOS(.v13),
        .iOS(.v17)
    ],
    products: [
        .library(name: "CoreEngine", targets: ["CoreEngine"]),
        .library(name: "GameLog", targets: ["GameLog"]),
        .library(name: "Debugger", targets: ["Debugger"]),
        .library(name: "GoStopUI", targets: ["GoStopUI"]),
        .library(name: "TestCLIKit", targets: ["TestCLIKit"]),
        .executable(name: "GoStopTestCLI", targets: ["GoStopTestCLI"]),
        .executable(name: "GoStopAgentRunner", targets: ["GoStopAgentRunner"])
    ],
    targets: [
        .target(
            name: "CoreEngine",
            path: "CoreEngine/Sources/CoreEngine"
        ),
        .target(
            name: "GameLog",
            dependencies: ["CoreEngine"],
            path: "GameLog/Sources/GameLog"
        ),
        .target(
            name: "Debugger",
            dependencies: ["CoreEngine", "GameLog"],
            path: "Debugger/Sources/Debugger"
        ),
        .target(
            name: "GoStopUI",
            dependencies: ["CoreEngine"],
            path: "App",
            sources: ["Sources/GoStopUI"],
            resources: [
                .process("Resources")
            ]
        ),
        .target(
            name: "TestCLIKit",
            dependencies: ["CoreEngine", "GameLog", "Debugger"],
            path: "TestCLI/Sources/TestCLIKit"
        ),
        .executableTarget(
            name: "GoStopTestCLI",
            dependencies: ["TestCLIKit"],
            path: "TestCLI/Sources/GoStopTestCLI"
        ),
        .executableTarget(
            name: "GoStopAgentRunner",
            dependencies: ["TestCLIKit"],
            path: "TestCLI/Sources/GoStopAgentRunner"
        ),
        .testTarget(
            name: "CoreEngineTests",
            dependencies: ["CoreEngine"],
            path: "Tests/CoreEngineTests"
        ),
        .testTarget(
            name: "GameLogTests",
            dependencies: ["GameLog", "CoreEngine"],
            path: "Tests/GameLogTests"
        ),
        .testTarget(
            name: "DebuggerTests",
            dependencies: ["Debugger", "CoreEngine", "GameLog"],
            path: "Tests/DebuggerTests"
        ),
        .testTarget(
            name: "TestCLIKitTests",
            dependencies: ["TestCLIKit", "CoreEngine"],
            path: "Tests/TestCLIKitTests"
        ),
        .testTarget(
            name: "GoStopUITests",
            dependencies: ["GoStopUI"],
            path: "Tests/GoStopUITests"
        )
    ]
)
