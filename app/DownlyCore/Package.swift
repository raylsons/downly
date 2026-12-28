// swift-tools-version: 6.0
import PackageDescription

// Núcleo do Downly: links, ferramentas, prévia, download, conversão e fila. Sem interface.
// Para checar avisos: swift build -Xswiftc -warnings-as-errors
let package = Package(
    name: "DownlyCore",
    defaultLocalization: "pt-BR",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "DownlyCore", targets: ["DownlyCore"]),
    ],
    targets: [
        .target(name: "DownlyCore"),
        .testTarget(
            name: "DownlyCoreTests",
            dependencies: ["DownlyCore"],
            resources: [.copy("Amostras")]
        ),
    ]
)
