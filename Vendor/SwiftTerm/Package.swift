// swift-tools-version:6.2
// Native macOS subset; upstream source is unchanged. No network dependencies.
import PackageDescription
let package = Package(
    name: "SwiftTerm",
    platforms: [.macOS(.v14)],
    products: [.library(name: "SwiftTerm", targets: ["SwiftTerm"])],
    targets: [
        .target(name: "SwiftTerm", exclude: ["Mac/README.md", "Apple/Metal/Shaders.metal"],
                plugins: [.plugin(name: "SwiftTermBuildInfoPlugin")]),
        .executableTarget(name: "SwiftTermBuildInfoGenerator"),
        .plugin(name: "SwiftTermBuildInfoPlugin", capability: .buildTool(), dependencies: ["SwiftTermBuildInfoGenerator"])
    ],
    swiftLanguageModes: [.v6]
)
