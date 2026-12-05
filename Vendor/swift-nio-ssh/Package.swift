// swift-tools-version:6.1
//
// SwiftNIO SSH's library target, from the copy of its sources kept here.
// See README.md.

import PackageDescription

let package = Package(
    name: "swift-nio-ssh",
    // The releases CryptoKit has ML-KEM from, for the hybrid key exchange.
    platforms: [
        .macOS("26.0"),
        .iOS("26.0"),
        .visionOS("26.0")
    ],
    products: [
        .library(name: "NIOSSH", targets: ["NIOSSH"])
    ],
    dependencies: [
        .package(url: "https://github.com/apple/swift-nio.git", from: "2.81.0"),
        .package(url: "https://github.com/apple/swift-crypto.git", "1.0.0"..<"6.0.0"),
        .package(url: "https://github.com/apple/swift-atomics.git", from: "1.0.2")
    ],
    targets: [
        .target(
            name: "NIOSSH",
            dependencies: [
                .product(name: "NIOCore", package: "swift-nio"),
                .product(name: "NIOConcurrencyHelpers", package: "swift-nio"),
                .product(name: "NIOFoundationCompat", package: "swift-nio"),
                .product(name: "Crypto", package: "swift-crypto"),
                .product(name: "Atomics", package: "swift-atomics")
            ],
            swiftSettings: [.enableUpcomingFeature("MemberImportVisibility")],
            linkerSettings: [.linkedFramework("Security")]
        )
    ]
)
