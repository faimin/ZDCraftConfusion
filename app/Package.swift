// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Confution",
    platforms: [.macOS(.v15)],
    products: [
        .executable(name: "ConfutionApp", targets: ["ConfutionApp"])
    ],
    targets: [
        .executableTarget(
            name: "ConfutionApp",
            path: "Sources/ConfutionApp",
            resources: [.copy("Resources/o200k_base.tiktoken"), .copy("Resources/tiktoken-LICENSE.txt"),
                        .copy("Resources/Original-Obfuscation-Handbook.zh-Hans.md")]
        ),
        .testTarget(
            name: "ConfutionAppTests",
            dependencies: ["ConfutionApp"],
            path: "Tests/ConfutionAppTests"
        )
    ],
    swiftLanguageModes: [.v6]
)
