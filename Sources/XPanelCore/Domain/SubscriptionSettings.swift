import Foundation

/// Настройки подписки панели (setting/all) и адреса подписки и файлов JSON/Clash
struct SubscriptionSettings: Equatable {
    var enabled = false
    var port = 2096
    var path = "/sub/"
    var domain = ""
    var uri = ""
    var https = false
    var jsonEnabled = false
    var jsonPath = "/json/"
    var jsonURI = ""
    var clashEnabled = false
    var clashPath = "/clash/"
    var clashURI = ""

    init() {}
    init(_ j: JSON) {
        enabled = j["subEnable"].bool
        port = j["subPort"].int == 0 ? 2096 : j["subPort"].int
        path = j["subPath"].string ?? "/sub/"
        domain = j["subDomain"].str
        uri = j["subURI"].str
        https = !j["subCertFile"].str.isEmpty
        jsonEnabled = j["subJsonEnable"].bool
        jsonPath = j["subJsonPath"].string ?? "/json/"
        jsonURI = j["subJsonURI"].str
        clashEnabled = j["subClashEnable"].bool
        clashPath = j["subClashPath"].string ?? "/clash/"
        clashURI = j["subClashURI"].str
    }

    private func build(uri: String, path: String, subId: String, host: String) -> String {
        func slashed(_ s: String) -> String { s.hasSuffix("/") ? s : s + "/" }
        if !uri.isEmpty { return slashed(uri) + subId }
        let h = domain.isEmpty ? host : domain
        let hostPart = h.contains(":") && !h.hasPrefix("[") ? "[\(h)]" : h
        let defaultPort = https ? 443 : 80
        let portPart = port == defaultPort ? "" : ":\(port)"
        var p = path.hasPrefix("/") ? path : "/" + path
        p = slashed(p)
        return "\(https ? "https" : "http")://\(hostPart)\(portPart)\(p)\(subId)"
    }

    /// Домен, на который настроена подписка: из «Домена» или из адреса подписки
    var publicHost: String? {
        if !domain.isEmpty { return domain }
        if let h = URL(string: uri)?.host, !h.isEmpty { return h }
        return nil
    }

    func url(subId: String, host: String) -> String? {
        enabled && !subId.isEmpty ? build(uri: uri, path: path, subId: subId, host: host) : nil
    }
    func jsonURL(subId: String, host: String) -> String? {
        enabled && jsonEnabled && !subId.isEmpty ? build(uri: jsonURI, path: jsonPath, subId: subId, host: host) : nil
    }
    func clashURL(subId: String, host: String) -> String? {
        enabled && clashEnabled && !subId.isEmpty ? build(uri: clashURI, path: clashPath, subId: subId, host: host) : nil
    }
}
