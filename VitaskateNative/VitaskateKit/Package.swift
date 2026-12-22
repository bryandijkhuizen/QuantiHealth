// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "VitaskateKit",
    defaultLocalization: "en",
    platforms: [.iOS("26.0"), .watchOS("26.0"), .macOS("26.0")],
    products: [
        .library(name: "VitaskateKit", targets: ["VitaskateKit"]),
        .library(name: "VitaskateUI", targets: ["VitaskateUI", "ScreensA", "ScreensB", "ScreensC", "ScreensW"]),
    ],
    targets: [
        .target(name: "VitaskateKit"),
        // De schermen uit het ontwerp. Geen logica: elk scherm krijgt zijn gegevens aangereikt.
        .target(name: "VitaskateUI", resources: [.process("Resources")]),
        // Nagemaakte sessies. Alleen voor tests en de opdrachtregel, niet in de app.
        .target(name: "SkateSimulatie", dependencies: ["VitaskateKit"]),
        .executableTarget(name: "meet", dependencies: ["VitaskateKit", "SkateSimulatie"]),
        // Tekent elk scherm als afbeelding en legt het naast het ontwerp. Alleen op de Mac.
        .target(name: "RenderKit", dependencies: ["VitaskateUI"]),
        .executableTarget(name: "render", dependencies: ["VitaskateUI", "RenderKit", "ScreensA", "ScreensB", "ScreensC", "ScreensW"]),
        .target(name: "ScreensA", dependencies: ["VitaskateUI"]),
        .target(name: "ScreensB", dependencies: ["VitaskateUI"]),
        .target(name: "ScreensC", dependencies: ["VitaskateUI"]),
        .target(name: "ScreensW", dependencies: ["VitaskateUI"]),
        .executableTarget(name: "renderA", dependencies: ["ScreensA", "RenderKit"]),
        .executableTarget(name: "renderB", dependencies: ["ScreensB", "RenderKit"]),
        .executableTarget(name: "renderC", dependencies: ["ScreensC", "RenderKit"]),
        .executableTarget(name: "renderW", dependencies: ["ScreensW", "RenderKit"]),
        .testTarget(name: "VitaskateKitTests", dependencies: ["VitaskateKit", "SkateSimulatie"]),
    ]
)
