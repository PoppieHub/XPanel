import Foundation

@testable import XPanelCore

final class MockURL: URLProtocol {
    struct Req {
        let method: String
        let url: URL
        /// Относительно базового пути панели
        let path: String
        let headers: [String: String]
        let body: Data?
        var json: [String: Any] { jsonObject(body) }
        var form: [String: String] {
            guard let body, let s = String(data: body, encoding: .utf8) else { return [:] }
            var out: [String: String] = [:]
            for pair in s.split(separator: "&") {
                let kv = pair.split(separator: "=", maxSplits: 1).map { String($0).removingPercentEncoding ?? String($0) }
                if kv.count == 2 { out[kv[0]] = kv[1] }
            }
            return out
        }
    }
    struct Resp {
        var code = 200
        var headers: [String: String] = ["Content-Type": "application/json"]
        var body = Data()
        var fail: URLError.Code? = nil
    }

    /// Обработчик живёт на главном акторе: подставная панель меняет своё состояние, а тесты его читают
    typealias Handler = @MainActor @Sendable (Req) -> Resp
    private static let state = Locked<(basePath: String, handler: Handler, log: [Req])>(("/", { _ in Resp(code: 404) }, []))
    static var basePath: String {
        get { state.value.basePath }
        set { state.value.basePath = newValue }
    }
    static var handler: Handler {
        get { state.value.handler }
        set { state.value.handler = newValue }
    }
    static var log: [Req] {
        get { state.value.log }
        set { state.value.log = newValue }
    }

    static func reset(basePath: String) {
        self.basePath = basePath
        log = []
        handler = { _ in Resp(code: 404) }
    }

    static func config() -> URLSessionConfiguration {
        let c = URLSessionConfiguration.ephemeral
        c.protocolClasses = [MockURL.self]
        return c
    }

    static func ok(_ obj: Any? = nil) -> Resp {
        var d: [String: Any] = ["success": true, "msg": ""]
        if let obj { d["obj"] = obj }
        return Resp(body: jsonData(d))
    }
    static func fail(_ msg: String) -> Resp { Resp(body: jsonData(["success": false, "msg": msg])) }
    static func status(_ code: Int, _ body: String = "", type: String = "text/plain") -> Resp {
        Resp(code: code, headers: ["Content-Type": type], body: Data(body.utf8))
    }

    static func requests(_ path: String) -> [Req] { log.filter { $0.path == path } }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        var body = request.httpBody
        if body == nil, let stream = request.httpBodyStream {
            stream.open()
            var d = Data()
            let buf = UnsafeMutablePointer<UInt8>.allocate(capacity: 4096)
            while stream.hasBytesAvailable {
                let n = stream.read(buf, maxLength: 4096)
                if n <= 0 { break }
                d.append(buf, count: n)
            }
            buf.deallocate()
            stream.close()
            body = d
        }
        let url = request.url!
        var path = url.path
        if path.hasPrefix(Self.basePath) { path = String(path.dropFirst(Self.basePath.count)) }
        if let raw = URLComponents(url: url, resolvingAgainstBaseURL: false)?.percentEncodedPath,
            raw.hasPrefix(Self.basePath)
        {
            path = String(raw.dropFirst(Self.basePath.count))
        }
        let req = Req(
            method: request.httpMethod ?? "GET", url: url, path: path,
            headers: request.allHTTPHeaderFields ?? [:], body: body)
        let r = DispatchQueue.main.sync {
            MainActor.assumeIsolated {
                Self.log.append(req)
                return Self.handler(req)
            }
        }
        if let f = r.fail {
            client?.urlProtocol(self, didFailWithError: URLError(f))
            return
        }
        let resp = HTTPURLResponse(url: url, statusCode: r.code, httpVersion: "HTTP/1.1", headerFields: r.headers)!
        client?.urlProtocol(self, didReceive: resp, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: r.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
