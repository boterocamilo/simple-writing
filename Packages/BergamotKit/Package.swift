// swift-tools-version: 5.10
import PackageDescription

// Offline translation with the Bergamot engine (Marian-NMT compiled to WASM), lifted from The Browser
// (BrowserCore/Translation/Bergamot, commit b86a0cd). See README.md for what changed and why.
//
// Which product to link:
// - BergamotModels: model catalogue, storage and downloads. Foundation only, no WebKit, so the
//   keyboard extension may link it.
// - BergamotEngine: the translator. Needs WebKit; for apps and the share extension, never the keyboard.
// - BergamotLicenses: the notices an app must show on its licences screen.
let package = Package(
    name: "BergamotKit",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: [
        .library(name: "BergamotModels", targets: ["BergamotModels"]),
        .library(name: "BergamotEngine", targets: ["BergamotEngine"]),
        .library(name: "BergamotLicenses", targets: ["BergamotLicenses"])
    ],
    targets: [
        .target(name: "BergamotModels"),
        // MPL-2.0 material only: the engine page, the worker and the WASM, with their licence.
        // `.copy`, never `.process`: the wasm must reach the bundle byte for byte.
        .target(name: "BergamotResources", resources: [.copy("engine")]),
        .target(name: "BergamotEngine", dependencies: ["BergamotModels", "BergamotResources"]),
        .target(name: "BergamotLicenses", resources: [.copy("NOTICES.txt")]),
        .testTarget(
            name: "BergamotKitTests",
            dependencies: ["BergamotModels", "BergamotEngine", "BergamotResources", "BergamotLicenses"]
        )
    ]
)
