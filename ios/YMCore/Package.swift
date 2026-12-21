// swift-tools-version:5.9
import PackageDescription

let package = Package(
    name: "YMCore",
    platforms: [.iOS(.v16), .macOS(.v14)],
    products: [
        .library(name: "YMCore", targets: ["YMCore"]),
        .executable(name: "ymessage-vectors", targets: ["ymessage-vectors"]),
        .executable(name: "ymessage-central", targets: ["ymessage-central"]),
    ],
    targets: [
        // libopus 1.5.2 (BSD-3-Clause), vendored, floating point, no assembly.
        .target(name: "COpus", path: "Sources/COpus", publicHeadersPath: "include",
                cSettings: [.headerSearchPath("config"), .headerSearchPath("celt"), .headerSearchPath("silk"),
                            .headerSearchPath("silk/float"), .headerSearchPath("src"),
                            .define("HAVE_CONFIG_H")]),
        .target(name: "YMCore", dependencies: ["COpus"]),
        .executableTarget(name: "ymessage-vectors", dependencies: ["YMCore"]),
        // Mac test central; the embedded Info.plist carries the Bluetooth usage string TCC requires.
        .executableTarget(name: "ymessage-central", dependencies: ["YMCore"], exclude: ["Info.plist"],
                          linkerSettings: [.unsafeFlags(["-Xlinker", "-sectcreate", "-Xlinker", "__TEXT",
                                                         "-Xlinker", "__info_plist", "-Xlinker", "Sources/ymessage-central/Info.plist"])]),
        .testTarget(name: "YMCoreTests", dependencies: ["YMCore"],
                    resources: [.copy("vectors.json")]),
    ]
)
