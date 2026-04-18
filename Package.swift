// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "npu_server",
    platforms: [
        .macOS(.v15)
    ],
    dependencies: [
        .package(url: "https://github.com/vapor/vapor.git", from: "4.102.0"),
        .package(url: "https://github.com/jpsim/Yams.git", from: "5.0.0"),
        .package(url: "https://github.com/huggingface/swift-transformers.git", from: "0.1.7")
    ],
    targets: [
        .executableTarget(
            name: "npu_server",
            dependencies: [
                .product(name: "Vapor", package: "vapor"),
                .product(name: "Yams", package: "Yams"),
                .product(name: "Transformers", package: "swift-transformers")
            ]
        ),
        .testTarget(
            name: "npu_serverTests",
            dependencies: [
                .target(name: "npu_server"),
                .product(name: "XCTVapor", package: "vapor"),
            ]
        ),
    ]
)
