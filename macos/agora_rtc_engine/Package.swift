// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "agora_rtc_engine",
    platforms: [
        .macOS("10.14")
    ],
    products: [
        .library(name: "agora-rtc-engine", targets: ["agora_rtc_engine"])
    ],
    dependencies: [
        // Native tag 4.7.1.120 uses four version components; pin its commit for SwiftPM.
        .package(url: "https://github.com/Shengwang-Lab/ShengwangRtcEngine_macOS.git", revision: "481e0fc3d88b8101beeba4340d7ba2ba1dc64bec"),
    ],
    targets: [
        .target(
            name: "agora_rtc_engine",
            dependencies: [
                .product(name: "RtcBasic", package: "ShengwangRtcEngine_macOS"),
                .product(name: "AINS", package: "ShengwangRtcEngine_macOS"),
                .product(name: "AINSLL", package: "ShengwangRtcEngine_macOS"),
                .product(name: "AudioBeauty", package: "ShengwangRtcEngine_macOS"),
                .product(name: "ClearVision", package: "ShengwangRtcEngine_macOS"),
                .product(name: "ContentInspect", package: "ShengwangRtcEngine_macOS"),
                .product(name: "SpatialAudio", package: "ShengwangRtcEngine_macOS"),
                .product(name: "VirtualBackground", package: "ShengwangRtcEngine_macOS"),
                .product(name: "AIAEC", package: "ShengwangRtcEngine_macOS"),
                .product(name: "AIAECLL", package: "ShengwangRtcEngine_macOS"),
                .product(name: "VQA", package: "ShengwangRtcEngine_macOS"),
                .product(name: "FaceDetection", package: "ShengwangRtcEngine_macOS"),
                .product(name: "FaceCapture", package: "ShengwangRtcEngine_macOS"),
                .product(name: "LipSync", package: "ShengwangRtcEngine_macOS"),
                .product(name: "VideoCodecEnc", package: "ShengwangRtcEngine_macOS"),
                .product(name: "VideoAv1CodecEnc", package: "ShengwangRtcEngine_macOS"),
                .product(name: "ScreenCapture", package: "ShengwangRtcEngine_macOS"),
                "AgoraRtcWrapper"
            ],
            cSettings: [
                .headerSearchPath("include/agora_rtc_engine")
            ],
            cxxSettings: [
                .unsafeFlags(["-std=c++14"])
            ]
        ),
        .binaryTarget(
            name: "AgoraRtcWrapper",
            url: "https://download.agora.io/sdk/release/AgoraIrisRTC_macOS-4.7.1.120-build.1.zip",
            checksum: "c37e8bd38bda5d4b5c2c09cac2c32e09057bf193e6a3274c74702e37320839f2"
        )
    ]
)
