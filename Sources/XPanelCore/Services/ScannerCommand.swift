import Foundation

/// Команды агента сканеров. В удалённый шелл попадают фиксированные строки, проверенные числа и адреса
/// (ScanAddress, RemoteURL); топик ntfy, адреса серверов и сам агент идут через stdin
enum ScannerCommand: Equatable, Sendable {
    case arch, status, update, uninstall, ntfyTest
    case events(since: Int)
    case install(ScanArch)
    case set(ScannerSwitch, Bool)
    case allow(ScanAddress), deny(ScanAddress), forget(ScanAddress)
    case listAdd(RemoteURL), listRemove(RemoteURL)
    /// Источник «только логировать»: визиты видны, блокировки нет
    case watch(ScanSource, Bool)
    /// Адреса серверов XPanel (JSON в stdin): их агент не блокирует
    case peers(Data)
    /// JSON настроек ntfy в stdin: топик не появляется в списке процессов
    case ntfy(Data)

    static let bin = "/usr/local/sbin/xpanel-scanwatch"
    /// Root или sudo без пароля; без прав агент отвечает «XPS_ERROR root required»
    private static let sudo = #"S=; [ "$(id -u)" = 0 ] || S="sudo -n"; "#
    private static let legacy = [
        "/usr/local/sbin/scanner-blocklist-update", "/usr/local/bin/traffic-guard", "/usr/local/bin/update-antiscanner.sh",
    ]

    private static func agent(_ args: String) -> String { sudo + "exec $S \(bin) " + args }

    var line: String {
        switch self {
        case .arch: "uname -m"
        case .status:
            Self.sudo + "if [ -x \(Self.bin) ]; then exec $S \(Self.bin) status; fi; l=; for f in \(Self.legacy.joined(separator: " ")); "
                + #"do [ -e "$f" ] && l="$l\"$f\","; done; echo "{\"installed\":false,\"legacy\":[${l%,}]}""#
        case .install:
            Self.sudo
                + #"command -v nft >/dev/null || { if command -v apt-get >/dev/null; then A="$S env DEBIAN_FRONTEND=noninteractive apt-get -y -q"; "#
                + #"$A install nftables >/dev/null 2>&1 || { $A update >/dev/null 2>&1 && $A install nftables >/dev/null 2>&1; }; "#
                + #"elif command -v dnf >/dev/null; then $S dnf install -y -q nftables >/dev/null; fi; }; "#
                + #"command -v nft >/dev/null || { echo XPS_NO_NFT; exit 79; }; "#
                + #"command -v systemctl >/dev/null || { echo XPS_NO_SYSTEMD; exit 80; }; "#
                + #"t=$(mktemp) && cat > "$t" && $S install -m 0755 "$t" "# + Self.bin + #" && rm -f "$t" && "#
                + "exec $S \(Self.bin) install"
        case .update: Self.agent("update")
        case .uninstall: Self.agent("uninstall")
        case .ntfyTest: Self.agent("ntfy-test")
        case .ntfy: Self.agent("ntfy")
        case .events(let since): Self.agent("events \(max(0, since))")
        case .set(let s, let on): Self.agent("set \(s.rawValue) \(on ? "on" : "off")")
        case .allow(let a): Self.agent("allow '\(a.value)'")
        case .deny(let a): Self.agent("deny '\(a.value)'")
        case .forget(let a): Self.agent("forget '\(a.value)'")
        case .listAdd(let u): Self.agent("list-add '\(u.value)'")
        case .listRemove(let u): Self.agent("list-remove '\(u.value)'")
        case .watch(let s, let on): Self.agent("watch \(s.rawValue) \(on ? "on" : "off")")
        case .peers: Self.agent("peers")
        }
    }

    /// Установка качает списки (RIPE, GitHub) — до нескольких минут
    var timeout: TimeInterval {
        switch self {
        case .install, .update, .listAdd: 300
        default: 60
        }
    }

    var input: Data? {
        switch self {
        case .install(let arch): ScanAgent.binary(arch)
        case .ntfy(let data), .peers(let data): data
        default: nil
        }
    }
}
