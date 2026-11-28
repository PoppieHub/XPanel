import AppKit
import Darwin
import Foundation

/// XPANEL_STRESS=<круги> вместе с XPANEL_DEMO и XPANEL_SELFSHOT=<папка>: гонять интерфейс по всем экранам
/// и записать рост памяти в stress.txt (поиск накоплений, которые не видит leaks)
@MainActor
enum Stress {
    static var rounds: Int? { ProcessInfo.processInfo.environment["XPANEL_STRESS"].flatMap(Int.init) }
    static weak var clients: ClientsUI?
    static weak var inbounds: InboundsUI?

    static func footprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<natural_t>.size)
        let kr = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return kr == KERN_SUCCESS ? info.phys_footprint : 0
    }

    static func run(rounds: Int, dir: String, ui: UIState, store: ServerStore, tunnels: TunnelManager) {
        guard rounds > 0, let server = store.servers.first, let session = tunnels.tunnel(for: server).panel,
            let inbound = session.inbounds.first, let client = session.clients.first
        else { exit(1) }

        Task {
            do {
                ui.route = .panel(server.id)
                session.tab = .overview
                try await Task.sleep(for: .seconds(2))
                let idleStart = measure()
                try await Task.sleep(for: .seconds(8))
                let activeStart = measure()
                var samples = [memory(0)]
                var openings = 0
                let tunnel = tunnels.tunnel(for: server)
                let clientPanels: [ClientsUI.Side] = [.edit(nil), .issue, .share(client)]

                for round in 0..<rounds {
                    if round.isMultiple(of: 5) {
                        let wide = (round / 5).isMultiple(of: 2)
                        NSApp.windows.first(where: \.isVisible)?.setContentSize(
                            wide ? CGSize(width: 1280, height: 820) : CGSize(width: 780, height: 560))
                    }
                    tunnel.panelExposed = round.isMultiple(of: 2)
                    session.tab = .clients
                    try await Task.sleep(for: .milliseconds(350))
                    for panel in clientPanels {
                        if clients != nil { openings += 1 }
                        clients?.panel = panel
                        try await Task.sleep(for: .milliseconds(350))
                        clients?.panel = nil
                        try await Task.sleep(for: .milliseconds(350))
                    }
                    session.tab = .inbounds
                    try await Task.sleep(for: .milliseconds(350))
                    if inbounds != nil { openings += 1 }
                    inbounds?.panel = .duplicate(inbound)
                    try await Task.sleep(for: .milliseconds(350))
                    inbounds?.panel = nil
                    try await Task.sleep(for: .milliseconds(350))
                    session.tab = .logs
                    try await Task.sleep(for: .milliseconds(350))
                    ui.route = .events(server.id)
                    try await Task.sleep(for: .milliseconds(350))
                    ui.route = .appSettings
                    try await Task.sleep(for: .milliseconds(350))
                    ui.route = .panel(server.id)
                    session.tab = .overview
                    try await Task.sleep(for: .milliseconds(350))
                    if (round + 1).isMultiple(of: 5) { samples.append(memory(round + 1)) }
                }
                tunnel.panelExposed = false
                let activeEnd = measure()
                try await Task.sleep(for: .seconds(8))
                let idleEnd = measure()
                samples.append(memory(rounds, prefix: "после простоя"))
                samples.append("открытий: \(openings)/\(rounds * (clientPanels.count + 1))")
                samples.append(cpu("CPU до прогона", idleStart, activeStart))
                samples.append(cpu("CPU под нагрузкой", activeStart, activeEnd))
                samples.append(cpu("CPU после прогона", activeEnd, idleEnd))
                try samples.joined(separator: "\n").write(toFile: dir + "/stress.txt", atomically: true, encoding: .utf8)
                exit(openings == rounds * (clientPanels.count + 1) ? 0 : 1)
            } catch {
                NSLog("XPanel stress test: %@", error.localizedDescription)
                exit(1)
            }
        }
    }

    private static func memory(_ round: Int, prefix: String = "круг") -> String {
        "\(prefix) \(round): \(String(format: "%.1f", Double(footprint()) / 1_048_576)) МиБ"
    }

    private static func measure() -> (wall: UInt64, cpu: UInt64) {
        (DispatchTime.now().uptimeNanoseconds, clock_gettime_nsec_np(CLOCK_PROCESS_CPUTIME_ID))
    }

    private static func cpu(_ label: String, _ start: (wall: UInt64, cpu: UInt64), _ end: (wall: UInt64, cpu: UInt64)) -> String {
        let percent = 100 * Double(end.cpu - start.cpu) / Double(end.wall - start.wall)
        return "\(label): \(String(format: "%.1f", percent))%"
    }
}
