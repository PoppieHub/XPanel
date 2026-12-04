import Darwin
import Foundation
import Synchronization

/// Доступ только у этого пользователя Mac: файл 0600 в папке приложения (0700) и проверка uid собеседника.
final class ControlSocket: Sendable {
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
    /// Все обработчики событий сокета идут на этой очереди; состояние — под `state`
    private let queue = DispatchQueue(label: "xpanel.control")
    /// Номер дескриптора после закрытия переиспользуется: ответ ищет своё соединение по номеру и id
    private struct Connection {
        let id: UInt64
        var source: DispatchSourceRead?
        var buffer = Data()
        var pending = 0
        var inputClosed = false
    }
    private struct State {
        var fd: Int32 = -1
        var listener: DispatchSourceRead?
        var clients: [Int32: Connection] = [:]
        var nextID: UInt64 = 0
    }
    private let state = Mutex(State())

    init(path: String, handler: @escaping Handler) {
        self.path = path
        self.handler = handler
    }

    /// Права выставляем до bind: между bind и chmod сокет не должен быть доступен другим
    func start() throws {
        unlink(path)
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw Failure(errorDescription: "socket: \(errno)") }
        var addr = sockaddr_un()
        addr.sun_family = sa_family_t(AF_UNIX)
        let capacity = MemoryLayout.size(ofValue: addr.sun_path)
        guard path.utf8.count < capacity else {
            close(fd)
            throw Failure(errorDescription: "socket path too long")
        }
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
        state.withLock {
            $0.fd = fd
            $0.listener = src
        }
        src.resume()
    }

    func stop() {
        queue.sync {
            state.withLock { s in
                s.listener?.cancel()
                s.listener = nil
                for (c, conn) in s.clients {
                    conn.source?.cancel()
                    close(c)
                }
                s.clients = [:]
                if s.fd >= 0 { close(s.fd) }
                s.fd = -1
            }
        }
        unlink(path)
    }

    private func acceptClient() {
        let c = accept(state.withLock { $0.fd }, nil, nil)
        guard c >= 0 else { return }
        var uid: uid_t = 0
        var gid: gid_t = 0
        guard getpeereid(c, &uid, &gid) == 0, uid == getuid() else {
            close(c)
            return
        }
        var one: Int32 = 1
        setsockopt(c, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout<Int32>.size))
        let src = DispatchSource.makeReadSource(fileDescriptor: c, queue: queue)
        let id = state.withLock { s in
            s.nextID += 1
            s.clients[c] = Connection(id: s.nextID, source: src)
            return s.nextID
        }
        src.setEventHandler { [weak self] in self?.readAvailable(fd: c, id: id) }
        src.resume()
    }

    /// Клиент закрыл запись (как nc после запроса): ответы на уже принятые строки всё равно отправляем
    private func readAvailable(fd: Int32, id: UInt64) {
        var chunk = [UInt8](repeating: 0, count: 65_536)
        let n = read(fd, &chunk, chunk.count)
        let lines = state.withLock { s -> [Data] in
            guard var conn = s.clients[fd], conn.id == id else { return [] }
            if n <= 0 || conn.buffer.count + n > 1_048_576 {
                conn.source?.cancel()
                conn.source = nil
                conn.inputClosed = true
                s.clients[fd] = conn
                if conn.pending == 0 { Self.drop(fd, from: &s) }
                return []
            }
            conn.buffer.append(contentsOf: chunk[0..<n])
            var lines: [Data] = []
            while let nl = conn.buffer.firstIndex(of: 0x0A) {
                let line = conn.buffer.subdata(in: conn.buffer.startIndex..<nl)
                conn.buffer.removeSubrange(conn.buffer.startIndex...nl)
                if !line.isEmpty { lines.append(line) }
            }
            conn.pending += lines.count
            s.clients[fd] = conn
            return lines
        }
        for line in lines {
            let handler = handler
            Task {
                let out = await handler(line) + [0x0A]
                self.queue.async { self.reply(out, fd: fd, id: id) }
            }
        }
    }

    private func reply(_ data: Data, fd: Int32, id: UInt64) {
        let current = state.withLock { s -> Bool in
            guard var conn = s.clients[fd], conn.id == id else { return false }
            conn.pending -= 1
            s.clients[fd] = conn
            return true
        }
        guard current else { return }
        send(data, to: fd)
        state.withLock { s in
            if let conn = s.clients[fd], conn.id == id, conn.inputClosed, conn.pending == 0 { Self.drop(fd, from: &s) }
        }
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

    private static func drop(_ fd: Int32, from s: inout State) {
        guard let conn = s.clients.removeValue(forKey: fd) else { return }
        conn.source?.cancel()
        close(fd)
    }
}
