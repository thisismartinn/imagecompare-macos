// swift-tools-version: 5.10

import PackageDescription

let package = Package(
    name: "ImageCompare",
    platforms: [
        .macOS(.v14),
    ],
    products: [
        .executable(
            name: "ImageCompare",
            targets: ["ImageCompareApp"]
        ),
        .library(
            name: "ImageCompareCore",
            targets: ["ImageCompareCore"]
        ),
    ],
    targets: [
        .target(
            name: "CrmgrSSIM",
            path: "third_party/ssim",
            exclude: [
                "CMakeLists.txt",
                "LICENSE",
                "src/ssim-version.h.in",
            ],
            sources: [
                "src/ssim.cpp",
                "src/ssim_sse.cpp",
                "src/ssim_avx.cpp",
                "src/ssim_fma.cpp",
                "src/ssim_neon.cpp",
                "src/ssim_parallel.cpp",
            ],
            publicHeadersPath: "include",
            cxxSettings: [
                .define("_USE_MATH_DEFINES"),
                .define("NDEBUG", .when(configuration: .release)),
                .headerSearchPath("include"),
                .headerSearchPath("src"),
            ]
        ),
        .target(
            name: "ImageCompareCore",
            dependencies: ["CrmgrSSIM"],
            path: "Sources/ImageCompareCore",
            linkerSettings: [
                .linkedFramework("CoreGraphics"),
                .linkedFramework("ImageIO"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
        .executableTarget(
            name: "ImageCompareApp",
            dependencies: ["ImageCompareCore"],
            path: "Sources/ImageCompareApp",
            linkerSettings: [
                .linkedFramework("AppKit"),
                .linkedFramework("QuartzCore"),
                .linkedFramework("UniformTypeIdentifiers"),
            ]
        ),
        .testTarget(
            name: "ImageCompareCoreTests",
            dependencies: ["ImageCompareCore"],
            path: "Tests/ImageCompareCoreTests"
        ),
    ],
    cxxLanguageStandard: .cxx17
)
