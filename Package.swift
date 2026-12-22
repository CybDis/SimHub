// swift-tools-version:5.9
import PackageDescription
let package = Package(
    name: "SimHub",
    platforms: [.macOS(.v14)],
    targets: [.executableTarget(name: "SimHub", path: "Sources/SimHub", exclude: ["Resources"])]
)
