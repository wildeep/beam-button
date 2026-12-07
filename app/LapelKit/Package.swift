// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "LapelKit",
    platforms: [.macOS(.v26)],
    products: [.library(name: "LapelKit", targets: ["LapelKit"])],
    targets: [
        .target(name: "LapelKit"),
        .testTarget(name: "LapelKitTests", dependencies: ["LapelKit"],
                    resources: [.copy("Fixtures")]),
    ]
)
