import Foundation

/// Демо-визиты сканеров за месяц: РКН через день, госсети изредка, поисковики каждый день
extension PanelSession {
    func loadScannersPreview(installed: Bool = true) {
        guard installed else {
            var s = ScannerStatus()
            s.legacy = []
            scanners.loadPreview(status: s, hits: [])
            return
        }
        var s = ScannerStatus()
        s.installed = true
        s.version = ScanAgent.version
        s.enabled = true
        s.block = true
        s.web = true
        s.active = true
        s.updated = Date().addingTimeInterval(-2 * 3600)
        s.sources = [
            .rkn: .init(on: true, count: 21), .gov: .init(on: true, count: 2960), .scan: .init(on: true, count: 29726),
            .auto: .init(on: true, count: 14), .manual: .init(on: true, count: 1),
        ]
        s.allow = ["203.0.113.50"]
        s.deny = ["198.51.100.7"]
        s.keep = ["192.0.2.10"]
        s.peers = (1...14).map { "198.18.\($0 * 7).\($0 * 13 % 250)" }
        let now = Date()
        var hits: [ScanHit] = []
        var seed: UInt64 = 7
        func rnd(_ n: Int) -> Int {
            seed = seed &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
            return Int((seed >> 33) % UInt64(n))
        }
        func visit(
            _ ago: TimeInterval, _ src: ScanSource, _ base: String, _ net: String, _ label: String, _ ports: [Int], _ act: ScanAction
        ) {
            let start = now.addingTimeInterval(-ago)
            let n = 1 + rnd(3)
            for i in 0..<(ports.count * n) {
                let p = ports[i % ports.count]
                let a: ScanAction = act == .drop && (p == 80 || p == 443) ? .web : act
                hits.append(
                    ScanHit(
                        time: start.addingTimeInterval(Double(i) * 3), ip: base.hasSuffix(".") ? base + String(10 + rnd(4)) : base, port: p,
                        proto: "tcp", source: src,
                        action: a,
                        network: net, label: label))
            }
        }
        visit(12 * 60, .rkn, "185.224.228.", "185.224.228.0-185.224.228.255", "CMU_GRCHC", [22, 443, 8443, 2096], .drop)
        for d in stride(from: 1, to: 30, by: 2) {
            visit(
                Double(d) * 86400 + Double(rnd(20)) * 3600, .rkn, "185.224.229.", "185.224.229.0-185.224.229.255", "CMU_GRCHC",
                [22, 443, 8443], .drop)
        }
        for d in stride(from: 0, to: 30, by: 5) {
            visit(
                Double(d) * 86400 + 5 * 3600, .gov, "83.242.155.", "83.242.155.160-83.242.155.175", "Аналитический центр при Правительстве",
                [443], .drop)
        }
        for h in 0..<(30 * 6) {
            let src: ScanSource = h % 5 == 0 ? .auto : .scan
            let label = src == .auto ? "" : ["censys", "shodan", "binaryedge", "internet-measurement"][h % 4]
            visit(
                Double(h) * 4 * 3600 + Double(rnd(3600)), src, "167.94.\(138 + h % 3).", "", label, [22, 80, 443, 3389, 8080].shuffled(),
                .drop)
        }
        visit(3 * 3600, .manual, "198.51.100.7", "198.51.100.7", "", [22], .drop)
        scanners.loadPreview(status: s, hits: hits.sorted { $0.time < $1.time })
    }
}
