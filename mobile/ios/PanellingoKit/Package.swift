// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "PanellingoKit",
    platforms: [.iOS(.v18), .macOS(.v14)],
    products: [
        .library(name: "PanellingoKit", targets: ["PanellingoKit"])
    ],
    targets: [
        .target(name: "PanellingoKit", path: "Sources/PanellingoKit"),
        .testTarget(
            name: "PanellingoKitTests",
            dependencies: ["PanellingoKit"],
            path: "Tests/PanellingoKitTests"
        )
    ],
    swiftLanguageModes: [.v5]
)
