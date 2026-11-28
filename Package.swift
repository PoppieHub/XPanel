// swift-tools-version:6.0
import PackageDescription

let package = Package(
    name: "XPanel",
    platforms: [.macOS(.v15)],
    dependencies: [.package(url: "https://github.com/sparkle-project/Sparkle.git", exact: "2.10.1")],
    targets: [
        .target(
            name: "XPanelCore", dependencies: [.product(name: "Sparkle", package: "Sparkle")], path: "Sources/XPanelCore",
            swiftSettings: [
                .swiftLanguageMode(.v5),
                .unsafeFlags(["-enable-testing"], .when(configuration: .debug)),
            ]),
        .executableTarget(
            name: "XPanel", dependencies: ["XPanelCore"], path: "Sources/XPanel",
            swiftSettings: [.swiftLanguageMode(.v5)],
            linkerSettings: [.unsafeFlags(["-Xlinker", "-rpath", "-Xlinker", "@executable_path/../Frameworks"])]),
        // Тесты: свой раннер (XCTest и Swift Testing без Xcode недоступны)
        .executableTarget(
            name: "xpanel-tests", dependencies: ["XPanelCore"], path: "Tests/XPanelTests",
            swiftSettings: [.swiftLanguageMode(.v5)]),
    ]
)
