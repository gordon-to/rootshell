// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "trzsz-ssh-rootshell",
    platforms: [
        .iOS("18.0"),
        .macCatalyst("18.0"),
        .macOS("15.0"),
        .visionOS("26.0"),
    ],
    products: [
        .library(name: "TrzszSSH", targets: ["TrzszSSH"]),
        .library(name: "VPNTunnel", targets: ["VPNTunnel"]),
        .library(name: "TsshKit", targets: ["TsshKit"]),
    ],
    targets: [
        .binaryTarget(
            name: "TrzszSSH",
            path: ".build/TrzszSSH.xcframework"
        ),
        .binaryTarget(
            name: "VPNTunnel",
            url: "https://github.com/kitknox/trzsz-ssh-rootshell/releases/download/v0.2.35/VPNTunnel.xcframework.zip",
            checksum: "b7ab27c1acfed7b339eea3fffc5b2fbb9acbf99de60be7f624695b5674e40551"
        ),
        .binaryTarget(
            name: "TsshKit",
            path: ".build/TsshKit.xcframework"
        ),
    ]
)
