// swift-tools-version:6.0
import PackageDescription

// The Swift half of the plugin; the web client and the server routes live on the main branch.
let package = Package(
    name: "LocalMediaPlugin",
    platforms: [.iOS(.v17)],
    products: [
        .library(name: "LocalMediaPlugin", targets: ["LocalMediaPlugin"]),
    ],
    dependencies: [
        .package(path: "../../nucleus-native-plugins"),
        .package(path: "../../apps/watchlist/plugin-kit"),
        .package(url: "https://github.com/NucleusHub/nucleus-native-ui", from: "0.1.0"),
    ],
    targets: [
        .target(
            name: "LocalMediaPlugin",
            dependencies: [
                .product(name: "NucleusPlugins", package: "nucleus-native-plugins"),
                .product(name: "WatchlistPluginKit", package: "plugin-kit"),
                .product(name: "NucleusUI", package: "nucleus-native-ui"),
            ],
            path: ".",
            exclude: ["native/Tests"],
            sources: ["native/Sources"],
            resources: [.copy("nucleus.plugin.json")]
        ),
    ]
)
