// swift-tools-version: 5.9
import Foundation
import PackageDescription

let frameworkPath = "Frameworks/BitMoneroNative.xcframework"
let packageDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
let hasNativeFramework = FileManager.default.fileExists(
    atPath: packageDirectory.appendingPathComponent(frameworkPath + "/Info.plist").path
)

let package = Package(
    name: "BitMonero",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [.library(name: "BitMonero", targets: ["BitMonero"])],
    targets: [
        .target(
            name: "BitMonero",
            dependencies: hasNativeFramework ? [.target(name: "BitMoneroNative", condition: .when(platforms: [.iOS]))] : []
        ),
        .testTarget(name: "BitMoneroTests", dependencies: ["BitMonero"])
    ] + (hasNativeFramework ? [.binaryTarget(name: "BitMoneroNative", path: frameworkPath)] : [])
)
