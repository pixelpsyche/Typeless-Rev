// swift-tools-version: 6.0
import PackageDescription

let packageDir = Context.packageDirectory

let package = Package(
    name: "Cadence",
    platforms: [
        .macOS("26.0")
    ],
    products: [
        .executable(name: "Cadence", targets: ["Cadence"]),
        .library(name: "CadenceCore", targets: ["CadenceCore"]),
    ],
    dependencies: [
        .package(url: "https://github.com/argmaxinc/WhisperKit", from: "1.1.0"),
    ],
    targets: [
        .target(
            name: "CLibrime",
            path: "Sources/CLibrime",
            publicHeadersPath: "include",
            cSettings: [
                .headerSearchPath("../../vendor/librime/dist/include"),
            ]
        ),
        .target(
            name: "CadenceCore",
            path: "Sources/Core",
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ]
        ),
        .executableTarget(
            name: "Cadence",
            dependencies: [
                "CadenceCore",
                "CLibrime",
                .product(name: "WhisperKit", package: "WhisperKit"),
            ],
            path: "Sources/Cadence",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-Xcc", "-I\(packageDir)/vendor/librime/dist/include"]),
            ],
            linkerSettings: [
                .unsafeFlags([
                    "-L\(packageDir)/vendor/librime/dist/lib",
                    "-lrime",
                    "-Xlinker", "-rpath",
                    "-Xlinker", "@executable_path/../Frameworks",
                ]),
            ]
        ),
        .testTarget(
            name: "CadenceTests",
            dependencies: ["CadenceCore"],
            path: "Tests",
            swiftSettings: [
                .swiftLanguageMode(.v5),
            ]
        ),
    ]
)
