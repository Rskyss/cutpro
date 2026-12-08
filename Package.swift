// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "CutPro",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .executable(name: "CutPro", targets: ["CutPro"])
    ],
    targets: [
        .executableTarget(
            name: "CutPro",
            path: "Sources/CutPro",
            swiftSettings: [
                .swiftLanguageMode(.v5)
            ],
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("SwiftUI"),
                .linkedFramework("ScreenCaptureKit"),
                .linkedFramework("Vision"),
                .linkedFramework("Carbon"),
                .linkedFramework("CoreImage"),
                .linkedFramework("UniformTypeIdentifiers")
            ]
        )
    ]
)
