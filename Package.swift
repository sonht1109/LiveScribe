// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "livescribe",
    platforms: [.macOS("14.4")],
    targets: [
        .target(name: "CTinyASR"),
        .target(
            name: "LiveScribeCore",
            dependencies: ["CTinyASR"],
            linkerSettings: [.unsafeFlags(["-L", "vendor", "-ltinyasr"])]
        ),
        .executableTarget(
            name: "livescribe",
            dependencies: ["LiveScribeCore"],
            linkerSettings: [
                .unsafeFlags([
                    // macOS reads the permission texts from this section.
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", "Info.plist",
                ])
            ]
        ),
        .executableTarget(name: "LiveScribeApp", dependencies: ["LiveScribeCore"]),
        .testTarget(name: "LiveScribeCoreTests", dependencies: ["LiveScribeCore"]),
    ]
)
