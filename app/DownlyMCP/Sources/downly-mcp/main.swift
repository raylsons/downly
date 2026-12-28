// downly-mcp: o programa que um agente de IA (Claude Code, app do Claude) abre para usar o Downly.
//
// Fala o protocolo MCP pela entrada e saída padrão e repassa cada pedido ao Downly por um socket
// local. Não baixa nada sozinho: quem faz o trabalho é o app (`DownlyAgents`), e os downloads
// aparecem na janela como os pedidos ali. Se o Downly estiver fechado, ele é aberto sem tirar a
// pessoa do que está fazendo.

import Foundation

// MARK: - O que o agente pode pedir

let instructions = """
O Downly baixa vídeos e músicas da internet para este Mac (YouTube e os outros sites que ele aceita), \
na mesma fila da janela do app: a pessoa vê a barra, pode pausar e o que fica pronto entra em Baixados.
Como usar: 1) ler_link mostra título, duração, qualidades e tamanhos reais (ou os itens de uma playlist); \
2) baixar põe na fila e devolve os download_id; 3) ver_downloads com esperar_segundos acompanha até \
ficar pronto e traz o caminho do arquivo; 4) pausar, continuar e cancelar agem nos download_id; \
5) ver_baixados lista o que já foi baixado, com o caminho de cada arquivo.
Sem pasta, os arquivos vão para as pastas dos Ajustes do Downly. Com pasta, use uma que já exista e que \
a pessoa pediu. Baixe só o que a pessoa pediu: o Downly é para uso pessoal, com conteúdo que ela pode baixar. \
Cancelar apaga só o que estava pela metade; arquivos prontos não são apagados por aqui.
"""

let tools = #"""
[
  {
    "name": "ler_link",
    "title": "Ler um link",
    "description": "Lê um link de vídeo, música, Short ou playlist e mostra o que dá para baixar: título, canal, duração, as qualidades que o vídeo realmente tem (com tamanho exato ou estimado), os formatos de música e o título/artista sugeridos. Numa playlist, lista os itens com id e posição. Use antes de baixar quando a pessoa quiser escolher qualidade ou itens.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "link": { "type": "string", "description": "O link completo, com https://. Ex.: https://www.youtube.com/watch?v=..." }
      },
      "required": ["link"]
    },
    "annotations": { "readOnlyHint": true, "openWorldHint": true }
  },
  {
    "name": "baixar",
    "title": "Baixar",
    "description": "Põe um vídeo, uma música ou itens de uma playlist na fila do Downly e volta na hora, sem esperar terminar. Devolve os download_id para acompanhar com ver_downloads. Sem qualidade ou formato, usa os preferidos dos Ajustes do Downly. Se o vídeo não tiver a qualidade pedida, vai na maior abaixo e avisa.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "link": { "type": "string", "description": "O link completo, com https://." },
        "tipo": { "type": "string", "enum": ["video", "musica"], "description": "video (padrão) ou musica (só o som)." },
        "qualidade": { "type": "string", "description": "Só vídeo. 4K, 1440p, 1080p, 720p, 480p, 360p ou melhor. Opcional." },
        "formato": { "type": "string", "enum": ["m4a", "mp3", "wav"], "description": "Só música. m4a (som original), mp3 (toca em tudo) ou wav (para edição). Opcional." },
        "titulo": { "type": "string", "description": "Só música avulsa: título gravado no arquivo. Opcional; sem ele vai o sugerido por ler_link." },
        "artista": { "type": "string", "description": "Só música avulsa: artista gravado no arquivo. Opcional." },
        "album": { "type": "string", "description": "Só música avulsa: álbum gravado no arquivo. Opcional." },
        "pasta": { "type": "string", "description": "Opcional. Caminho completo de uma pasta que já existe, dentro da pasta do usuário ou num disco em /Volumes. Sem isto, vai para a pasta de vídeos ou de músicas dos Ajustes." },
        "itens": { "type": "array", "items": { "type": ["string", "integer"] }, "description": "Só playlist: os ids ou as posições (1, 2, 3…) dos itens, como ler_link mostrou." },
        "todos": { "type": "boolean", "description": "Só playlist: baixar todos os itens disponíveis." }
      },
      "required": ["link"]
    },
    "annotations": { "readOnlyHint": false, "destructiveHint": false, "openWorldHint": true }
  },
  {
    "name": "ver_downloads",
    "title": "Acompanhar downloads",
    "description": "Diz em que pé estão os downloads: na_fila, baixando (com etapa, porcentagem, velocidade e tempo restante), pausado, pronto (com o caminho do arquivo), falhou (com o motivo e o que fazer) ou cancelado. Com esperar_segundos, só responde quando todos pararem ou o tempo acabar; num download longo, chame de novo.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "download_ids": { "type": "array", "items": { "type": "string" }, "description": "Opcional. Os download_id devolvidos por baixar. Sem isto, mostra toda a lista de downloads do Downly agora." },
        "esperar_segundos": { "type": "number", "minimum": 0, "maximum": 45, "description": "Opcional. Até quantos segundos esperar (no máximo 45)." }
      }
    },
    "annotations": { "readOnlyHint": true, "openWorldHint": false }
  },
  {
    "name": "pausar",
    "title": "Pausar downloads",
    "description": "Pausa downloads que estão baixando ou na fila. O que já foi baixado fica guardado; continuar retoma de onde parou.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "download_ids": { "type": "array", "items": { "type": "string" }, "minItems": 1, "description": "Os download_id a pausar." }
      },
      "required": ["download_ids"]
    },
    "annotations": { "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": false }
  },
  {
    "name": "continuar",
    "title": "Continuar downloads",
    "description": "Continua downloads pausados ou tenta de novo os que falharam. Eles voltam para a fila na mesma posição.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "download_ids": { "type": "array", "items": { "type": "string" }, "minItems": 1, "description": "Os download_id a continuar." }
      },
      "required": ["download_ids"]
    },
    "annotations": { "readOnlyHint": false, "destructiveHint": false, "idempotentHint": true, "openWorldHint": true }
  },
  {
    "name": "cancelar",
    "title": "Cancelar downloads",
    "description": "Cancela downloads e apaga o que eles já tinham baixado pela metade. Não apaga arquivos prontos. Use só quando a pessoa pedir.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "download_ids": { "type": "array", "items": { "type": "string" }, "minItems": 1, "description": "Os download_id a cancelar." }
      },
      "required": ["download_ids"]
    },
    "annotations": { "readOnlyHint": false, "destructiveHint": true, "idempotentHint": true, "openWorldHint": false }
  },
  {
    "name": "ver_baixados",
    "title": "Ver Baixados",
    "description": "Lista o que o Downly já baixou, do mais recente para o mais antigo, com o caminho de cada arquivo e se ele ainda está lá. Serve para achar um arquivo e usar em outro programa.",
    "inputSchema": {
      "type": "object",
      "properties": {
        "busca": { "type": "string", "description": "Opcional. Palavras do título, canal, artista ou álbum." },
        "tipo": { "type": "string", "enum": ["video", "musica"], "description": "Opcional. Só vídeos ou só músicas." },
        "limite": { "type": "integer", "minimum": 1, "maximum": 200, "description": "Opcional. Quantos itens trazer (padrão 30)." }
      }
    },
    "annotations": { "readOnlyHint": true, "openWorldHint": false }
  }
]
"""#

// MARK: - Conversa com o Downly

struct Unreachable: Error {}

/// `DOWNLY_SOCKET` aponta para outra cópia do app, nos testes; aí nenhum app é aberto sozinho.
let testSocket = ProcessInfo.processInfo.environment["DOWNLY_SOCKET"]
let socketPath = testSocket ?? FileManager.default.homeDirectoryForCurrentUser
    .appendingPathComponent("Library/Application Support/Downly/agentes.sock").path

func connectToDownly() -> Int32? {
    let fd = socket(AF_UNIX, SOCK_STREAM, 0)
    guard fd >= 0 else { return nil }
    var address = sockaddr_un()
    address.sun_family = sa_family_t(AF_UNIX)
    let bytes = Array(socketPath.utf8) + [0]
    guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else {
        close(fd)
        return nil
    }
    withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
    let status = withUnsafePointer(to: &address) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
    }
    guard status == 0 else {
        close(fd)
        return nil
    }
    var on: Int32 = 1
    setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
    // Ler uma playlist grande demora; ver_downloads espera até 45 s.
    var limit = timeval(tv_sec: 180, tv_usec: 0)
    setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
    return fd
}

let launchLock = NSLock()

/// Abre o Downly que contém este programa, sem tirar a pessoa do que está fazendo, e espera ele
/// atender.
func openDownly() -> Int32? {
    launchLock.lock()
    defer { launchLock.unlock() }
    if let fd = connectToDownly() { return fd }
    guard testSocket == nil else { return nil }
    let executable = (Bundle.main.executableURL ?? URL(fileURLWithPath: CommandLine.arguments[0])).resolvingSymlinksInPath()
    // Downly.app/Contents/Helpers/downly-mcp
    let app = executable.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    let open = Process()
    open.executableURL = URL(fileURLWithPath: "/usr/bin/open")
    open.arguments = app.pathExtension == "app" ? ["-g", app.path] : ["-g", "-b", "com.downly.app"]
    // A saída padrão é do protocolo: nada mais pode escrever nela.
    open.standardOutput = FileHandle.nullDevice
    open.standardError = FileHandle.nullDevice
    guard (try? open.run()) != nil else { return nil }
    for _ in 0..<80 {
        usleep(250_000)
        if let fd = connectToDownly() { return fd }
    }
    return nil
}

func askDownly(_ tool: String, _ arguments: [String: Any]) throws -> [String: Any] {
    guard let fd = connectToDownly() ?? openDownly() else { throw Unreachable() }
    defer { close(fd) }
    let request = try JSONSerialization.data(withJSONObject: ["tool": tool, "arguments": arguments]) + Data([0x0A])
    try request.withUnsafeBytes { raw in
        var sent = 0
        while sent < raw.count {
            let count = write(fd, raw.baseAddress! + sent, raw.count - sent)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { throw Unreachable() }
            sent += count
        }
    }
    var reply = Data()
    var buffer = [UInt8](repeating: 0, count: 64 * 1024)
    while true {
        let count = read(fd, &buffer, buffer.count)
        if count < 0, errno == EINTR { continue }
        guard count >= 0 else { throw Unreachable() }
        if count == 0 { break }
        reply.append(contentsOf: buffer[..<count])
    }
    guard let object = try? JSONSerialization.jsonObject(with: reply) as? [String: Any] else { throw Unreachable() }
    return object
}

// MARK: - Protocolo MCP

let outputLock = NSLock()

func reply(_ id: Any, _ body: [String: Any]) {
    var message = body
    message["jsonrpc"] = "2.0"
    message["id"] = id
    guard let data = try? JSONSerialization.data(withJSONObject: message, options: [.withoutEscapingSlashes]) else { return }
    outputLock.lock()
    defer { outputLock.unlock() }
    FileHandle.standardOutput.write(data + Data([0x0A]))
}

func fail(_ id: Any, _ code: Int, _ message: String) {
    reply(id, ["error": ["code": code, "message": message]])
}

func callTool(_ name: String, _ arguments: [String: Any]) -> [String: Any] {
    func content(_ text: String, isError: Bool) -> [String: Any] {
        ["content": [["type": "text", "text": text]], "isError": isError]
    }
    guard let answer = try? askDownly(name, arguments) else {
        var message = "O Downly não respondeu. Abra o Downly neste Mac e tente de novo."
        if name == "baixar" { message += " Antes, veja com ver_downloads se o download já entrou na fila." }
        return content(message, isError: true)
    }
    guard answer["ok"] as? Bool == true, let result = answer["result"],
          let data = try? JSONSerialization.data(withJSONObject: result, options: [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]) else {
        return content(answer["error"] as? String ?? "O Downly não conseguiu atender o pedido.", isError: true)
    }
    return content(String(decoding: data, as: UTF8.self), isError: false)
}

let toolList = try! JSONSerialization.jsonObject(with: Data(tools.utf8)) as! [[String: Any]]
let toolNames = Set(toolList.compactMap { $0["name"] as? String })
let knownVersions = ["2025-11-25", "2025-06-18", "2025-03-26", "2024-11-05"]
signal(SIGPIPE, SIG_IGN)

while let line = readLine(strippingNewline: true) {
    if line.allSatisfy(\.isWhitespace) { continue }
    guard let message = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any] else {
        fail(NSNull(), -32700, "JSON inválido")
        continue
    }
    // Sem id é um aviso (por exemplo, "initialized"): não tem resposta.
    guard let method = message["method"] as? String, let id = message["id"] else { continue }
    let params = message["params"] as? [String: Any] ?? [:]
    switch method {
    case "initialize":
        let asked = params["protocolVersion"] as? String ?? ""
        reply(id, ["result": [
            "protocolVersion": knownVersions.contains(asked) ? asked : knownVersions[0],
            "capabilities": ["tools": [String: Any]()],
            "serverInfo": ["name": "downly", "title": "Downly", "version": "1.0"],
            "instructions": instructions,
        ]])
    case "ping":
        reply(id, ["result": [String: Any]()])
    case "tools/list":
        reply(id, ["result": ["tools": toolList]])
    case "tools/call":
        guard let name = params["name"] as? String, toolNames.contains(name) else {
            fail(id, -32602, "Função desconhecida")
            continue
        }
        let arguments = params["arguments"] as? [String: Any] ?? [:]
        // Cada pedido na sua vez própria: acompanhar um download longo não trava os outros.
        nonisolated(unsafe) let request = (id: id, arguments: arguments)
        Thread.detachNewThread { reply(request.id, ["result": callTool(name, request.arguments)]) }
    default:
        fail(id, -32601, "Método desconhecido: \(method)")
    }
}
