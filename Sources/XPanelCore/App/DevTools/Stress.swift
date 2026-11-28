import Darwin
import Foundation

/// XPANEL_STRESS=<круги> вместе с XPANEL_DEMO и XPANEL_SELFSHOT=<папка>: гонять интерфейс по всем экранам
/// и записать рост памяти в stress.txt (поиск накоплений, которые не видит leaks)
@MainActor
enum Stress {
    static var rounds: Int? { ProcessInfo.processInfo.environment["XPANEL_STRESS"].flatMap(Int.init) }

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
        guard let s = store.servers.first else { return }
        let session = tunnels.tunnel(for: s).panel
        typealias Step = () -> Void
        let steps: [Step] = [
            {
                ui.route = .panel(s.id); session?.tab = .overview
            },
            { session?.tab = .clients },
            { SelfShot.pending = "generator" },
            { SelfShot.pending = "newclient" },
            { session?.tab = .inbounds },
            { SelfShot.pending = "newreality" },
            { session?.tab = .logs },
            { ui.route = .events(s.id) },
            { ui.route = .serverSettings(s.id) },
            { ui.route = .appSettings },
            { ui.route = .newServer },
            { ui.route = s.id == store.servers.last?.id ? .panel(s.id) : .panel(store.servers.last!.id) },
        ]
        var samples: [(Int, UInt64)] = []
        var i = 0
        func tick() {
            let round = i / steps.count
            if round >= rounds {
                samples.append((round, footprint()))
                let mb = { (b: UInt64) in String(format: "%.1f", Double(b) / 1_048_576) }
                var text = samples.map { "круг \($0.0): \(mb($0.1)) МБ" }.joined(separator: "\n")
                if samples.count > 2 {
                    let warm = samples[1].1, last = samples.last!.1
                    text += "\nрост после прогрева: \(mb(last > warm ? last - warm : 0)) МБ за \(rounds - samples[1].0) кругов"
                }
                try? text.write(toFile: dir + "/stress.txt", atomically: true, encoding: .utf8)
                exit(0)
            }
            if i % steps.count == 0, round % 5 == 0 { samples.append((round, footprint())) }
            steps[i % steps.count]()
            i += 1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: tick)
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5, execute: tick)
    }
}
