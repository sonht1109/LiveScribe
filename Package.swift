// swift-tools-version:5.10
import PackageDescription

let package = Package(
    name: "livescribe",
    platforms: [.macOS("14.4")],
    targets: [
        .target(name: "CTinyASR"),
        .executableTarget(
            name: "livescribe",
            dependencies: ["CTinyASR"],
            linkerSettings: [
                .unsafeFlags([
                    "-L", "vendor", "-ltinyasr",
                    // macOS reads the permission texts from this section.
                    "-Xlinker", "-sectcreate", "-Xlinker", "__TEXT", "-Xlinker", "__info_plist", "-Xlinker", "Info.plist",
                ])
            ]
        ),
    ]
)
