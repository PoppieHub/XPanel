import Foundation
import SwiftUI

struct ServerBadge: View {
    let server: Server
    var size: CGFloat = 30
    var body: some View {
        let tint = ServerTint.color(server.tint)
        ZStack {
            RoundedRectangle(cornerRadius: size * 0.3, style: .continuous)
                .fill(LinearGradient(colors: [tint, tint.opacity(0.72)], startPoint: .topLeading, endPoint: .bottomTrailing))
            if server.symbol.isEmpty && server.displayName.isEmpty {
                Image(systemName: "server.rack").font(.system(size: size * 0.42, weight: .semibold)).foregroundStyle(.white)
            } else if server.symbol.isEmpty {
                Text(String(server.displayName.prefix(1)).uppercased())
                    .font(.system(size: size * 0.46, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
            } else {
                Text(server.symbol).font(.system(size: size * 0.55))
            }
        }
        .frame(width: size, height: size)
    }
}

struct ProtoBadge: View {
    let proto: String
    var body: some View {
        let colors: [String: UInt32] = [
            "vless": 0x4F7CFF, "vmess": 0x8B5CF6, "trojan": 0xEF5B7B,
            "shadowsocks": 0x2CC5B5, "wireguard": 0x4CB860, "hysteria": 0xF2A93B,
            "hysteria2": 0xF2A93B,
        ]
        let c = Color(hex: colors[proto] ?? 0x64748B)
        Text(short)
            .font(.system(size: 11, weight: .heavy, design: .rounded))
            .lineLimit(1).minimumScaleFactor(0.6)
            .padding(.horizontal, 3)
            .foregroundStyle(.white)
            .frame(width: 44, height: 44)
            .background(c, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
    private var short: String {
        switch proto {
        case "shadowsocks": return "SS"
        case "wireguard": return "WG"
        case "hysteria", "hysteria2": return "HY2"
        case "dokodemo-door", "tunnel": return "DOKO"
        case "trojan": return "TRJ"
        case "socks", "mixed": return "SOCKS"
        default: return String(proto.prefix(6)).uppercased()
        }
    }
}
