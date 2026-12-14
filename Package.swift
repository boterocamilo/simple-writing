// swift-tools-version: 5.10
import Foundation
import PackageDescription

// HarperBridge.xcframework is built by scripts/build-harper-xcframework.sh and is not committed.
// Without it the package still builds and tests; only HarperKit (and the keyboard's Harper layer) is left out.
let harperBridgePath = "Vendor/HarperBridge/HarperBridge.xcframework"
let hasHarper = FileManager.default.fileExists(atPath: Context.packageDirectory + "/" + harperBridgePath)

var products: [Product] = [
    .executable(name: "Simple", targets: ["Simple"]),
    // Shared writing engine (spelling, style rules, on-device AI); also used by the iOS app and keyboard in iOS/.
    .library(name: "SimpleCore", targets: ["SimpleCore"]),
    .library(name: "SimpleTranslate", targets: ["SimpleTranslate"])
]
var targets: [Target] = [
    .target(name: "SimpleCore"),
    // Translation for the apps and the share extension (Bergamot needs WebKit). Never the keyboard.
    .target(name: "SimpleTranslate", dependencies: [
        "SimpleCore",
        .product(name: "BergamotEngine", package: "BergamotKit"),
        .product(name: "BergamotLicenses", package: "BergamotKit")
    ], resources: [.copy("Resources/RustNotices.txt")]),
    .executableTarget(
        name: "Simple",
        // Translation (BergamotKit) is for the Mac app only. SimpleCore stays free of it, because the keyboard links SimpleCore.
        dependencies: [
            "SimpleCore",
            "SimpleTranslate"
        ],
        // FoundationModels only exists on macOS 26+; weak-link it so the app still launches on 14/15 with AI checks off.
        linkerSettings: [.unsafeFlags(["-Xlinker", "-weak_framework", "-Xlinker", "FoundationModels"])]
    ),
    .testTarget(
        name: "SimpleTests",
        dependencies: ["Simple", "SimpleCore", "SimpleTranslate"],
        resources: [.copy("Fixtures")]
    )
]
if hasHarper {
    // Thin Swift wrapper over the C ABI in rust/harper-bridge (module CHarperBridge comes from the xcframework).
    products.append(.library(name: "HarperKit", targets: ["HarperKit"]))
    targets.append(.binaryTarget(name: "CHarperBridge", path: harperBridgePath))
    targets.append(.target(name: "HarperKit", dependencies: ["CHarperBridge"]))
    targets.append(.testTarget(name: "HarperKitTests", dependencies: ["HarperKit"]))
    // The Mac app links harper-core in process (LocalHarper); without the xcframework it falls back to harper-ls.
    if let app = targets.firstIndex(where: { $0.name == "Simple" }) { targets[app].dependencies.append("HarperKit") }
}

let package = Package(
    name: "Simple",
    platforms: [.macOS(.v14), .iOS(.v17)],
    products: products,
    dependencies: [.package(path: "Packages/BergamotKit")],
    targets: targets
)
