import Darwin
import Foundation

struct ProcResult {
    let code: Int32
    let out: String
    /// Пусто, если stderr слит с out
    var err = ""
}

/// Запуск утилиты без шелла: аргументы передаются массивом.
/// Ожидание процесса блокирует поток — поэтому на GCD, а не в пуле Swift Concurrency (он размером с число ядер).
/// stdin (`input`) пишется в своём потоке: процесс читает его, пока мы читаем вывод, иначе оба ждут друг друга.
func runTool(
    _ path: String, _ args: [String], timeout: TimeInterval = 20, env extra: [String: String] = [:], separateErrors: Bool = false,
    input: Data? = nil
) async -> ProcResult {
    await withCheckedContinuation { c in
        DispatchQueue.global(qos: .userInitiated).async {
            c.resume(returning: runToolBlocking(path, args, timeout: timeout, env: extra, separateErrors: separateErrors, input: input))
        }
    }
}

private func runToolBlocking(
    _ path: String, _ args: [String], timeout: TimeInterval, env extra: [String: String], separateErrors: Bool, input: Data?
) -> ProcResult {
    let p = Process()
    p.executableURL = URL(fileURLWithPath: path)
    p.arguments = args
    let inPipe = Pipe()
    p.standardInput = input == nil ? FileHandle.nullDevice : inPipe
    let pipe = Pipe()
    let errPipe = Pipe()
    p.standardOutput = pipe
    p.standardError = separateErrors ? errPipe : pipe
    p.environment = AskpassChannel.processEnvironment(adding: extra)
    do { try p.run() } catch { return ProcResult(code: -1, out: error.localizedDescription) }
    DispatchQueue.global().asyncAfter(deadline: .now() + timeout) { if p.isRunning { p.terminate() } }
    if let input {
        DispatchQueue.global().async {
            try? inPipe.fileHandleForWriting.write(contentsOf: input)
            try? inPipe.fileHandleForWriting.close()
        }
    }
    let errors = Locked(Data())
    let group = DispatchGroup()
    if separateErrors {
        DispatchQueue.global().async(group: group) { errors.value = errPipe.fileHandleForReading.readDataToEndOfFile() }
    }
    let data = pipe.fileHandleForReading.readDataToEndOfFile()
    p.waitUntilExit()
    group.wait()
    return ProcResult(
        code: p.terminationStatus, out: String(data: data, encoding: .utf8) ?? "", err: String(decoding: errors.value, as: UTF8.self))
}

/// Проверка порта — короткий блокирующий connect, тоже вне пула Swift Concurrency
func isLocalPortOpenAsync(_ port: Int) async -> Bool {
    await withCheckedContinuation { c in
        DispatchQueue.global(qos: .userInitiated).async { c.resume(returning: isLocalPortOpen(port)) }
    }
}

func isLocalPortOpen(_ port: Int) -> Bool {
    let fd = socket(AF_INET, SOCK_STREAM, 0)
    guard fd >= 0 else { return false }
    defer { close(fd) }
    var addr = sockaddr_in()
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = in_port_t(UInt16(port).bigEndian)
    addr.sin_addr.s_addr = inet_addr("127.0.0.1")
    let r = withUnsafePointer(to: &addr) {
        $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
            connect(fd, $0, socklen_t(MemoryLayout<sockaddr_in>.size))
        }
    }
    return r == 0
}
