// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Luma",
    platforms: [.macOS(.v15)],
    products: [.executable(name: "Luma", targets: ["Luma"])],
    targets: [.executableTarget(name: "Luma", path: "Sources")]
)
