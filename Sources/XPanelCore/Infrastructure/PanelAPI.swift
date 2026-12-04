import Foundation

/// HTTP-клиент панели. Ходит только на 127.0.0.1:<локальный порт туннеля>.
final class PanelAPI: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    enum Failure: LocalizedError, Equatable {
        case unauthorized
        case notFound
        case http(Int)
        case panel(String)
        case badResponse
        case unreachable

        var errorDescription: String? {
            switch self {
            case .unauthorized: return L("errors.api.unauthorized")
            case .notFound: return L("errors.api.notFound")
            case .http(let c): return L("errors.api.http \(c)")
            case .panel(let m): return m.isEmpty ? L("errors.api.panel") : m
            case .badResponse: return L("errors.api.badResponse")
            case .unreachable: return L("errors.api.unreachable")
            }
        }
    }

    let base: URL
    var bearer: String?
    private var csrf: String?
    private let customConfig: URLSessionConfiguration?
    /// Cookies только в памяти, без системных прокси для 127.0.0.1
    private lazy var session: URLSession = {
        let c = customConfig ?? URLSessionConfiguration.ephemeral
        c.httpCookieAcceptPolicy = .always
        c.httpShouldSetCookies = true
        c.timeoutIntervalForRequest = 20
        c.urlCache = nil
        c.requestCachePolicy = .reloadIgnoringLocalCacheData
        c.connectionProxyDictionary = [:]
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    init(base: URL, configuration: URLSessionConfiguration? = nil) {
        self.base = base
        self.customConfig = configuration
    }

    /// Закрытие и создание задач — под одной блокировкой: задача в уже закрытой URLSession бросает исключение
    /// Objective-C и роняет приложение (опрос мог успеть начать запрос, пока сессию закрывали).
    private let lock = NSLock()
    private var closed = false

    func invalidate() {
        lock.lock(); defer { lock.unlock() }
        guard !closed else { return }
        closed = true
        session.invalidateAndCancel()
    }

    private final class TaskRef: @unchecked Sendable {
        let lock = NSLock()
        var task: URLSessionTask?
        var cancelled = false
    }

    private func send(_ r: URLRequest) async throws -> (Data, URLResponse) {
        let ref = TaskRef()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (cont: CheckedContinuation<(Data, URLResponse), Error>) in
                lock.lock()
                if closed { lock.unlock(); cont.resume(throwing: Failure.unreachable); return }
                let t = session.dataTask(with: r) { data, resp, error in
                    if let error {
                        cont.resume(throwing: error)
                    } else if let data, let resp {
                        cont.resume(returning: (data, resp))
                    } else {
                        cont.resume(throwing: Failure.badResponse)
                    }
                }
                lock.unlock()
                ref.lock.lock()
                ref.task = t
                let cancel = ref.cancelled
                ref.lock.unlock()
                if cancel { t.cancel() }
                t.resume()
            }
        } onCancel: {
            ref.lock.lock()
            ref.cancelled = true
            let t = ref.task
            ref.lock.unlock()
            t?.cancel()
        }
    }

    var cookies: [HTTPCookie] {
        lock.lock(); defer { lock.unlock() }
        return closed ? [] : session.configuration.httpCookieStorage?.cookies ?? []
    }

    /// Тело `[String: Any]` не Sendable: сериализуем на стороне вызывающего, дальше уходит только Data
    @discardableResult
    nonisolated(nonsending) func call(
        _ method: String, _ path: String, json: Any? = nil, form: [String: String]? = nil,
        headers: [String: String] = [:], retry: Bool = true
    ) async throws -> JSON {
        let body = try json.map { try JSONSerialization.data(withJSONObject: $0) }
        return try await request(method, path, body: body, form: form, headers: headers, retry: retry)
    }

    private func request(
        _ method: String, _ path: String, body: Data?, form: [String: String]?, headers: [String: String], retry: Bool
    ) async throws -> JSON {
        guard let url = URL(string: path, relativeTo: base), url.host == "127.0.0.1" else { throw Failure.badResponse }
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.setValue("application/json", forHTTPHeaderField: "Accept")
        r.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        if let b = bearer { r.setValue("Bearer \(b)", forHTTPHeaderField: "Authorization") }
        for (k, v) in headers { r.setValue(v, forHTTPHeaderField: k) }
        if method != "GET", let c = csrf { r.setValue(c, forHTTPHeaderField: "X-CSRF-Token") }
        if let body {
            r.httpBody = body
            r.setValue("application/json", forHTTPHeaderField: "Content-Type")
        } else if let form {
            var comps = URLComponents()
            comps.queryItems = form.map { URLQueryItem(name: $0.key, value: $0.value) }
            r.httpBody = (comps.percentEncodedQuery ?? "")
                .replacingOccurrences(of: "+", with: "%2B")
                .data(using: .utf8)
            r.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")
        }

        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await send(r)
        } catch let e as URLError
            where [
                .cannotConnectToHost, .networkConnectionLost, .timedOut,
                .badServerResponse, .secureConnectionFailed, .cannotParseResponse,
            ].contains(e.code)
        {
            throw Failure.unreachable
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0

        if code == 403, retry, bearer == nil, method != "GET" {
            await refreshCSRF()
            return try await request(method, path, body: body, form: form, headers: headers, retry: false)
        }
        if code == 401 || code == 403 || (300..<400).contains(code) { throw Failure.unauthorized }
        if code == 404 { throw Failure.notFound }

        guard let j = JSON.parse(data) else {
            if let s = String(data: data.prefix(200), encoding: .utf8), s.lowercased().contains("<html") {
                throw Failure.unauthorized
            }
            if !(200..<300).contains(code) { throw Failure.http(code) }
            throw Failure.badResponse
        }
        if case .object(let o) = j, let ok = o["success"] {
            if !ok.bool { throw Failure.panel(j["msg"].str) }
            return j["obj"]
        }
        if !(200..<300).contains(code) { throw Failure.http(code) }
        return j
    }

    /// 0 — панель не отвечает
    func statusCode(_ path: String) async -> Int {
        let url = path.isEmpty ? base : (URL(string: path, relativeTo: base) ?? base)
        var r = URLRequest(url: url)
        r.httpMethod = "GET"
        guard let (_, resp) = try? await send(r) else { return 0 }
        return (resp as? HTTPURLResponse)?.statusCode ?? 0
    }

    func refreshCSRF() async {
        if let t = try? await call("GET", "csrf-token", retry: false).string, !t.isEmpty { csrf = t }
    }

    func twoFactorEnabled() async -> Bool {
        (try? await call("POST", "getTwoFactorEnable"))?.bool ?? false
    }

    func login(user: String, password: String, otp: String?) async throws {
        var body: [String: String] = ["username": user, "password": password]
        if let otp, !otp.isEmpty { body["twoFactorCode"] = otp }
        do {
            try await call("POST", "login", json: body, retry: false)
        } catch Failure.badResponse, Failure.http(400), Failure.http(415) {
            try await call("POST", "login", form: body, retry: false)
        }
        await refreshCSRF()
    }

    /// Самоподписанный сертификат панели допустим: трафик и так идёт внутри SSH
    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            challenge.protectionSpace.host == "127.0.0.1",
            let trust = challenge.protectionSpace.serverTrust
        {
            completionHandler(.useCredential, URLCredential(trust: trust))
        } else {
            completionHandler(.performDefaultHandling, nil)
        }
    }

    /// Редирект означает «иди логинься»: не следуем
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}
