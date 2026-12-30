// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "AILabBoundary",
    platforms: [.macOS(.v13), .iOS(.v16)],
    products: [
        .library(name: "PipelineBoundary", targets: ["PipelineBoundary"]),
        .executable(name: "ailab-pro", targets: ["AILabPro"])
    ],
    targets: [
        .target(name: "PipelineBoundary"),
        .executableTarget(name: "AILabPro", dependencies: ["PipelineBoundary"]),
        .testTarget(name: "PipelineBoundaryTests", dependencies: ["PipelineBoundary"])
    ]
)
