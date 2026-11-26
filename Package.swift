// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "pspe",
    platforms: [.macOS(.v13)],
    targets: [
        .target(name: "Core", swiftSettings: [.swiftLanguageMode(.v5)]),
        .executableTarget(
            name: "pspe-cli",
            dependencies: ["Core"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        .executableTarget(
            name: "pspeApp",
            dependencies: ["Core"],
            swiftSettings: [.swiftLanguageMode(.v5)]
        ),
        // 仅安装 Command Line Tools 时没有 XCTest / 可用的 swift-testing 运行器，
        // 因此单元测试以独立可执行文件提供：swift run pspe-selftest
        .executableTarget(
            name: "pspe-selftest",
            dependencies: ["Core"],
            path: "Tests/CoreTests",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-enable-testing"]),
            ]
        ),
    ]
)
