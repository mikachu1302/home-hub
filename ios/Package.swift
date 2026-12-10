// swift-tools-version:5.9
import PackageDescription

// The platform-neutral part of the iPhone app: models, parsing, the setup link, the Android TV protocol, the data
// tables. No UIKit/SwiftUI/Network, so it also builds and tests on Linux (`swift test` in this folder). It mirrors
// android/.../core (file by file) and android/.../tv's protocol files (TV/, from tv-remote's iOS port).
let package = Package(
    name: "HomeHubCore",
    platforms: [.iOS(.v16), .macOS(.v13)],
    products: [.library(name: "HomeHubCore", targets: ["HomeHubCore"])],
    targets: [
        .target(name: "HomeHubCore"),
        .testTarget(name: "HomeHubCoreTests", dependencies: ["HomeHubCore"]),
    ]
)
