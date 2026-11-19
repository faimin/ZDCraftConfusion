// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Confution",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "ConfutionCore", targets: ["ConfutionCore"]),
        .executable(name: "ConfutionApp", targets: ["ConfutionApp"])
    ],
    targets: [
        .target(name: "ConfutionCore"),
        .executableTarget(name: "ConfutionApp", dependencies: ["ConfutionCore"]),
        .testTarget(name: "ConfutionCoreTests", dependencies: ["ConfutionCore"], exclude: ["Fixtures"])
    ],
    swiftLanguageModes: [.v6]
)
