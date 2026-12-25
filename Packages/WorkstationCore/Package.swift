// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "WorkstationCore",
    platforms: [.macOS(.v26)],
    products: [
        .library(name: "Domain", targets: ["Domain"]),
        .library(name: "Application", targets: ["Application"]),
        .library(name: "Adapters", targets: ["Adapters"]),
        .library(name: "TestSupport", targets: ["TestSupport"]),
    ],
    targets: [
        // Domínio: sem SwiftUI, rede, subprocessos ou SDKs de fornecedor.
        .target(name: "Domain"),
        // Aplicação: casos de uso, protocolo base dos conectores e portas.
        .target(name: "Application", dependencies: ["Domain"]),
        // Adaptadores de saída: CLIs, processos, HTTP, voz e armazenamento.
        .target(name: "Adapters", dependencies: ["Domain", "Application"]),
        // Fakes determinísticos para testes e prévias.
        .target(name: "TestSupport", dependencies: ["Domain", "Application"]),
        .testTarget(name: "DomainTests", dependencies: ["Domain"]),
        .testTarget(name: "ApplicationTests", dependencies: ["Domain", "Application", "TestSupport"]),
        .testTarget(
            name: "AdaptersTests",
            dependencies: ["Domain", "Application", "Adapters", "TestSupport"],
            resources: [.copy("Fixtures")]
        ),
    ]
)
