// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "npu_server",
    platforms: [
       .macOS(.v13)
    ],
    dependencies: [
        // 💧 A server-side Swift web framework.
        .package(url: "https://github.com/vapor/vapor.git", from: "4.89.0"),
    ],
    targets: [
        .executableTarget(
            name: "npu_server",
            dependencies: [
                .product(name: "Vapor", package: "vapor")
            ],
            swiftSettings: [
                .unsafeFlags(["-cross-module-optimization"], .when(configuration: .release))
            ]
        ),
        .testTarget(
            name: "npu_serverTests",
            dependencies: [
                .target(name: "npu_server"),
                .product(name: "XCTVapor", package: "vapor"),
            ])
    ]
)
