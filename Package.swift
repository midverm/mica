// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Mica",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Mica", targets: ["Mica"])],
    dependencies: [.package(path: "Vendor/SwiftTerm")],
    targets: [
        .executableTarget(
            name: "Mica",
            dependencies: ["SwiftTerm"],
            resources: [.copy("AgentLogos")],
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-platform_version", "-Xlinker", "macos", "-Xlinker", "14.0", "-Xlinker", "26.0"])]
        ),
        .testTarget(name: "MicaTests", dependencies: ["Mica", "SwiftTerm"], swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
