// swift-tools-version: 6.1
// WexSpeech: FluidAudio with only what Wex uses, speech to text. An empty trait
// list leaves out its talking half, whose word data is under the GPL. Xcode
// 26.3 has no setting for this in the project, so it is set here.
import PackageDescription

let package = Package(
    name: "WexSpeech",
    platforms: [.macOS(.v14)],
    products: [
        .library(name: "WexSpeech", targets: ["WexSpeech"]),
    ],
    dependencies: [
        .package(url: "https://github.com/FluidInference/FluidAudio", exact: "0.18.6", traits: []),
    ],
    targets: [
        .target(name: "WexSpeech", dependencies: [.product(name: "FluidAudio", package: "FluidAudio")]),
    ]
)
