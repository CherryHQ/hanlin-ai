// swift-tools-version: 6.0
import PackageDescription

let package = Package(
    name: "HanlinKit",
    platforms: [.iOS(.v18), .macOS(.v13)],
    products: [
        .library(name: "HanlinKit", targets: ["HLDocuments", "HLMCP", "HLAgent", "HLFoundation", "HLLocal", "HLMath", "HLModels", "HLTextModel", "HLTextKit", "HLRuntime", "HLTools"]),
        .library(name: "HLFoundation", targets: ["HLFoundation"])
    ],
    targets: [
        .target(name: "HLDocuments", resources: [.process("Resources")]),
        .testTarget(name: "HLDocumentsTests", dependencies: ["HLDocuments"]),
        .target(name: "HLMCP", dependencies: ["HLFoundation", "HLRuntime"]),
        .testTarget(name: "HLMCPTests", dependencies: ["HLMCP"]),
        .target(name: "HLAgent"),
        .testTarget(name: "HLAgentTests", dependencies: ["HLAgent"]),
        .target(name: "HLFoundation"),
        .target(name: "HLLocal", dependencies: ["HLFoundation"]),
        .testTarget(name: "HLLocalTests", dependencies: ["HLLocal"]),
        .target(name: "HLMath"),
        .testTarget(name: "HLMathTests", dependencies: ["HLMath"]),
        .target(name: "HLTools"),
        .testTarget(name: "HLToolsTests", dependencies: ["HLTools", "HLFoundation"]),
        .target(name: "HLRuntime", dependencies: ["HLDocuments"], resources: [.copy("Pyodide")]),
        .testTarget(name: "HLRuntimeTests", dependencies: ["HLRuntime"]),
        .target(name: "HLTextModel"),
        .target(name: "HLTextKit", dependencies: ["HLTextModel"]),
        .testTarget(name: "HLTextModelTests", dependencies: ["HLTextModel"]),
        .target(name: "HLModels", dependencies: ["HLFoundation"], resources: [.process("Resources")]),
        .testTarget(name: "HLFoundationTests", dependencies: ["HLFoundation"]),
        .testTarget(name: "HLModelsTests", dependencies: ["HLModels"])
    ]
)
