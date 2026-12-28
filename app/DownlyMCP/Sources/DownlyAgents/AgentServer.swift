import Darwin
import Foundation

/// O socket local onde o `downly-mcp` entrega os pedidos dos agentes. Um pedido por conexão: uma
/// linha de JSON, uma resposta, e a conexão fecha.
///
/// Só atende processos do mesmo usuário (o arquivo é 0600 e cada conexão confere o uid de quem
/// chama). O app abre ao iniciar e fecha ao sair.
public final class AgentServer: @unchecked Sendable {
    public typealias Handler = @Sendable (Data) async -> Data

    /// `~/Library/Application Support/Downly/agentes.sock` no uso normal.
    public static func socketURL(support: URL) -> URL {
        support.appending(path: "agentes.sock")
    }

    /// Maior pedido aceito.
    static let maximumRequest = 1 << 20

    private let path: String
    private let handler: Handler
    private let lock = NSLock()
    private var listener: Int32 = -1

    public init(socket: URL, handler: @escaping Handler) {
        self.path = socket.path
        self.handler = handler
    }

    deinit { stop() }

    /// Começa a atender. Falha se outro Downly já atende no mesmo arquivo.
    public func start() throws(AgentFailure) {
        lock.lock()
        defer { lock.unlock() }
        guard listener < 0 else { return }
        let folder = URL(fileURLWithPath: path).deletingLastPathComponent()
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if let other = Self.connect(path) {
            close(other)
            throw AgentFailure("Outro Downly já atende os agentes neste Mac.")
        }
        unlink(path)

        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw AgentFailure("Não deu para abrir o socket dos agentes (\(errno)).") }
        guard var address = Self.address(path) else {
            close(fd)
            throw AgentFailure("O caminho do socket dos agentes é longo demais: \(path)")
        }
        // Criado já só com permissão do usuário.
        let previous = umask(0o077)
        let bound = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(previous)
        guard bound == 0, chmod(path, 0o600) == 0, listen(fd, 16) == 0 else {
            let code = errno
            close(fd)
            throw AgentFailure("Não deu para atender os agentes em \(path) (\(code)).")
        }
        listener = fd
        let thread = Thread { [weak self] in self?.acceptLoop(fd) }
        thread.name = "Downly agentes"
        thread.start()
    }

    /// Para de atender e apaga o arquivo do socket.
    public func stop() {
        lock.lock()
        defer { lock.unlock() }
        guard listener >= 0 else { return }
        // Fechar o socket solta o `accept` da outra linha de execução.
        shutdown(listener, SHUT_RDWR)
        close(listener)
        listener = -1
        unlink(path)
    }

    private var isRunning: Bool {
        lock.lock()
        defer { lock.unlock() }
        return listener >= 0
    }

    private func acceptLoop(_ fd: Int32) {
        while true {
            let connection = accept(fd, nil, nil)
            if connection < 0 {
                if errno == EINTR || errno == ECONNABORTED { continue }
                return
            }
            guard isRunning else {
                close(connection)
                return
            }
            var uid: uid_t = 0
            var gid: gid_t = 0
            guard getpeereid(connection, &uid, &gid) == 0, uid == getuid() else {
                close(connection)
                continue
            }
            var on: Int32 = 1
            setsockopt(connection, SOL_SOCKET, SO_NOSIGPIPE, &on, socklen_t(MemoryLayout<Int32>.size))
            var limit = timeval(tv_sec: 10, tv_usec: 0)
            setsockopt(connection, SOL_SOCKET, SO_RCVTIMEO, &limit, socklen_t(MemoryLayout<timeval>.size))
            let handler = handler
            // Cada pedido na sua vez: esperar um download longo não trava os outros.
            Thread.detachNewThread {
                guard let request = Self.readLine(connection) else {
                    close(connection)
                    return
                }
                Task {
                    let reply = await handler(request)
                    Self.writeAll(connection, reply + Data([0x0A]))
                    close(connection)
                }
            }
        }
    }

    // MARK: - Socket

    static func address(_ path: String) -> sockaddr_un? {
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { return nil }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        return address
    }

    static func connect(_ path: String) -> Int32? {
        guard var address = address(path) else { return nil }
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { return nil }
        let status = withUnsafePointer(to: &address) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { Darwin.connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        guard status == 0 else {
            close(fd)
            return nil
        }
        return fd
    }

    /// Lê até a primeira quebra de linha (ou o fim), no máximo `maximumRequest`.
    static func readLine(_ fd: Int32) -> Data? {
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while data.count <= maximumRequest {
            let count = read(fd, &buffer, buffer.count)
            if count < 0, errno == EINTR { continue }
            guard count > 0 else { break }
            if let newline = buffer[..<count].firstIndex(of: 0x0A) {
                data.append(contentsOf: buffer[..<newline])
                return data
            }
            data.append(contentsOf: buffer[..<count])
        }
        return data.isEmpty || data.count > maximumRequest ? nil : data
    }

    static func writeAll(_ fd: Int32, _ data: Data) {
        data.withUnsafeBytes { raw in
            guard let base = raw.baseAddress else { return }
            var sent = 0
            while sent < raw.count {
                let count = write(fd, base + sent, raw.count - sent)
                if count < 0, errno == EINTR { continue }
                guard count > 0 else { return }
                sent += count
            }
        }
    }
}
