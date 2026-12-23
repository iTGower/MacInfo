// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "Numlex",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "NumlexCore", targets: ["NumlexCore"])
    ],
    targets: [
        .target(
            name: "NumlexCore",
            path: "Sources/NumlexCore"
        )
    ]
)
