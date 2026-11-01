// swift-tools-version: 6.0
import PackageDescription
let package = Package(
    name: "OpenGymNative",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "OpenGymCore", targets: ["OpenGymCore"]), .executable(name: "opengym", targets: ["OpenGymCLI"])],
    targets: [
        .target(name: "OpenGymCore"),
        .executableTarget(name: "OpenGymCLI", dependencies: ["OpenGymCore"]),
        .testTarget(name: "OpenGymCoreTests", dependencies: ["OpenGymCore"], resources: [.copy("Fixtures")])
    ]
)
