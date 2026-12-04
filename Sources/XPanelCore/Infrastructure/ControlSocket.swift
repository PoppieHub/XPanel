import Darwin
import Foundation

/// Доступ только у этого пользователя Mac: файл 0600 в папке приложения (0700) и проверка uid собеседника.
final class ControlSocket: @unchecked Sendable {
    typealias Handler = @Sendable (Data) async -> Data

    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    static let enabledKey = "controlSocketEnabled"
    /// Свой путь для демо: путь во временной папке длиннее лимита Unix-сокета в 104 байта
    static var overridePath: String? { ProcessInfo.processInfo.environment["XPANEL_CONTROL_SOCKET"] }
    static var defaultPath: String { overridePath ?? AppPaths.dir().appendingPathComponent("control.sock").path }

    let path: String
    private let handler: Handler
    private let queue = DispatchQueue(label: "xpanel.control")
    private var fd: Int32 = -1
    private var listener: DispatchSourceRead?
    /// Номер дескриптора после закрытия переиспользуется: ответ ищет своё соединение по объекту, а не по номеру.
    /// Поля меняются только на `queue`, поэтому объект можно передавать в задачу обработчика.
    private final class Connection: @unchecked Sendable {
        let fd: Int32
        var source: DispatchSourceRead?
        var buffer = Data()
        var pending = 0
        var inputClosed = false
        init(fd: Int32) { self.fd = fd }
    }
    private var clients: [Int32: Connection] = [:]

    init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    /// Права выставляем до bind: между bind и chmod сокет не должен быть доступен другим
    func start() throws {
        unlink(path)
        fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure(errorDescription: "socket: \(errno)") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < capacity else { close(fd); throw Failure(errorDescription: "socket path too long") }
        withUnsafeMutablePointer(to: &addr.sun_path) {
            $0.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strcpy($0, path) }
        }
        let old = umask(0o177)
        let bound = withUnsafePointer(to: &addr) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) }
        }
        umask(old)
        guard bound == 0, listen(fd, 8) == 0 else {
            close(fd)
            throw Failure(errorDescription: "bind/listen: \(errno)")
        }
        chmod(path, 0o600)
        let src = DispatchSource.makeReadSource(fileDescriptor: fd, queue: queue)
        src.setEventHandler { [weak self] in self?.acceptClient() }
        src.resume()
        listener = src
    }

    func stop() {
        queue.sync {
            listener?.cancel()
            listener = nil
            for (c, conn) in clients {
                conn.source?.cancel()
                close(c)
            }
            clients = [:]
            if fd >= 0 { close(fd) }
            fd = -1
        }
        unlink(path)
    }

    private func acceptClient() {
        let c = accept(fd, nil, nil)
        guard c >= 0 else { return }
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else {
            close(c)
            return
        }
        var one: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let conn = Connection(fd: c)
        let src = DispatchSource.makeReadSource(fileDescriptor: c, queue: queue)
        src.setEventHandler { [weak self] in self?.readAvailable(conn) }
        conn.source = src
        clients[c] = conn
        src.resume()
    }

    /// Клиент закрыл запись (как nc после запроса): ответы на уже принятые строки всё равно отправляем
    private func readAvailable(_ conn: Connection) {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let n = read(conn.fd, &chunk, chunk.count)
        if n <= 0 || conn.buffer.count + n > 1_048_576 {
            conn.source?.cancel()
            conn.source = nil
            conn.inputClosed = true
            if conn.pending == 0 { drop(conn) }
            return
        }
        conn.buffer.append(contentsOf: chunk[0..<n])
        while let nl = conn.buffer.firstIndex(of: 0x0A) {
            let line = conn.buffer.subdata(in: conn.buffer.startIndex..<nl)
            conn.buffer.removeSubrange(conn.buffer.startIndex...nl)
            if line.isEmpty { continue }
            conn.pending += 1
            let handler = handler
            Task {
                let out = await handler(line) + [0x0A]
                self.queue.async { self.reply(out, to: conn) }
            }
        }
    }

    private func reply(_ data: Data, to conn: Connection) {
        conn.pending -= 1
        if clients[conn.fd] === conn { send(data, to: conn.fd) }
        if conn.inputClosed, conn.pending == 0 { drop(conn) }
    }

    private func send(_ data: Data, to c: Int32) {
        data.withUnsafeBytes { raw in
            var off = 0
            while off < raw.count {
                let n = write(c, raw.baseAddress! + off, raw.count - off)
                if n <= 0 { break }
                off += n
            }
        }
    }

    private func drop(_ conn: Connection) {
        guard clients[conn.fd] === conn else { return }
        conn.source?.cancel()
        clients[conn.fd] = nil
        close(conn.fd)
    }
}
