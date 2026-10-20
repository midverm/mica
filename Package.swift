// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Mica",
    platforms: [.macOS(.v14)],
    products: [.executable(name: "Mica", targets: ["Mica"])],
    dependencies: [.package(path: "Vendor/SwiftTerm")],
    targets: [
        .executableTarget(name: "Mica", dependencies: ["SwiftTerm"], swiftSettings: [.swiftLanguageMode(.v5)]),
        .testTarget(name: "MicaTests", dependencies: ["Mica", "SwiftTerm"], swiftSettings: [.swiftLanguageMode(.v5)])
    ]
)
