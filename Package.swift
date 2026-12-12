// swift-tools-version:6.2
import PackageDescription

let package = Package(
    name: "Asteral",
    platforms: [.macOS(.v15)],
    dependencies: [
        // Vendored terminal emulator for Asteral Code (MIT, Miguel de Icaza), pinned at v1.99.1.
        .package(path: "Vendor/SwiftTerm"),
    ],
    targets: [
        /// Shared brand: Nebula palette, type, components, Nova and effort levels.
        .target(name: "AsteralBrand", path: "Sources/AsteralBrand"),
        .executableTarget(
            name: "Asteral",
            dependencies: ["AsteralBrand"],
            path: "Sources/Asteral",
            swiftSettings: [.unsafeFlags(["-Osize"], .when(configuration: .release))]
        ),
        .executableTarget(
            name: "AsteralCode",
            dependencies: ["AsteralBrand", .product(name: "SwiftTerm", package: "SwiftTerm")],
            path: "Sources/AsteralCode"
        ),
    ],
    swiftLanguageModes: [.v5]
)
