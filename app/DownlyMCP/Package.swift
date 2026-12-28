// swift-tools-version: 6.0
import PackageDescription

// Agentes de IA (MCP) no Downly.
//
// - `downly-mcp`: o programa que o agente (Claude Code, app do Claude) abre. Fala o protocolo MCP
//   pela entrada e saída padrão e repassa cada pedido ao app por um socket local. Vai em
//   `Downly.app/Contents/Helpers`.
// - `DownlyAgents`: o lado do app. Recebe os pedidos no socket e executa as funções pelo
//   `AgentHost`, que o app implementa (veja `ParaOApp/`). Não depende do núcleo: os tipos daqui
//   são simples, e o adaptador do app converte.
//
// Testar: swift test
let package = Package(
    name: "DownlyMCP",
    defaultLocalization: "pt-BR",
    platforms: [.macOS(.v15)],
    products: [
        .library(name: "DownlyAgents", targets: ["DownlyAgents"]),
        .executable(name: "downly-mcp", targets: ["downly-mcp"]),
    ],
    targets: [
        .target(name: "DownlyAgents"),
        .executableTarget(name: "downly-mcp"),
        .testTarget(name: "DownlyAgentsTests", dependencies: ["DownlyAgents"]),
    ]
)
