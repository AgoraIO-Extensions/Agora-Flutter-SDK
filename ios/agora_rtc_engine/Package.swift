// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "agora_rtc_engine",
    platforms: [
        .iOS("12.0"),
    ],
    products: [
        .library(name: "agora-rtc-engine", targets: ["agora_rtc_engine"])
    ],
    dependencies: [
        .package(url: "https://github.com/Shengwang-Lab/ShengwangRtcEngine_iOS.git", exact: "4.7.1-rc1.120"),
    ],
    targets: [
        .target(
            name: "agora_rtc_engine",
            dependencies: [
                .product(name: "RtcBasic", package: "ShengwangRtcEngine_iOS"),
                .product(name: "AINS", package: "ShengwangRtcEngine_iOS"),
                .product(name: "AINSLL", package: "ShengwangRtcEngine_iOS"),
                .product(name: "AudioBeauty", package: "ShengwangRtcEngine_iOS"),
                .product(name: "ClearVision", package: "ShengwangRtcEngine_iOS"),
                .product(name: "ContentInspect", package: "ShengwangRtcEngine_iOS"),
                .product(name: "SpatialAudio", package: "ShengwangRtcEngine_iOS"),
                .product(name: "VirtualBackground", package: "ShengwangRtcEngine_iOS"),
                .product(name: "AIAEC", package: "ShengwangRtcEngine_iOS"),
                .product(name: "AIAECLL", package: "ShengwangRtcEngine_iOS"),
                .product(name: "VQA", package: "ShengwangRtcEngine_iOS"),
                .product(name: "FaceDetection", package: "ShengwangRtcEngine_iOS"),
                .product(name: "FaceCapture", package: "ShengwangRtcEngine_iOS"),
                .product(name: "LipSync", package: "ShengwangRtcEngine_iOS"),
                .product(name: "VideoCodecEnc", package: "ShengwangRtcEngine_iOS"),
                .product(name: "VideoAv1CodecEnc", package: "ShengwangRtcEngine_iOS"),
                .product(name: "ReplayKit", package: "ShengwangRtcEngine_iOS"),
                "AgoraRtcWrapper"
            ],
            cSettings: [
                .headerSearchPath("include/agora_rtc_engine")
            ]
        ),
        .binaryTarget(
            name: "AgoraRtcWrapper",
            url: "https://download.agora.io/sdk/release/AgoraIrisRTC_iOS-4.7.1.120-build.1.zip",
            checksum: "4869957f76227dd81df16f1676d5c98c8e757f05f8d8ccde3f76a6af1a08a357"
        )
    ]
)
