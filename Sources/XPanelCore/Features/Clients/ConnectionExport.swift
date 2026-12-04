import AppKit
import Foundation
import SwiftUI

@MainActor
enum ConnectionExport {
    static func text(_ items: [IssuedConnection], sub: (IssuedConnection) -> String? = { _ in nil }) -> String {
        items.filter { $0.error == nil }.map { c in
            var lines = [c.email]
            if let s = sub(c) { lines.append(L("access.export.subscription \(s)")) }
            return (lines + c.links).joined(separator: "\n")
        }.joined(separator: "\n\n") + "\n"
    }

    static func saveText(_ text: String, server: String) {
        let p = NSSavePanel()
        p.nameFieldStringValue = L("access.export.fileName \(server)") + ".txt"
        p.allowedContentTypes = [.plainText]
        if p.runModal() == .OK, let url = p.url {
            try? text.write(to: url, atomically: true, encoding: .utf8)
        }
    }

    @discardableResult
    static func writeQR(_ items: [IssuedConnection], to dir: URL) -> Int {
        var n = 0
        for c in items where c.error == nil {
            for (i, link) in c.links.enumerated() {
                guard let img = QR.image(link), let tiff = img.tiffRepresentation,
                    let png = NSBitmapImageRep(data: tiff)?.representation(using: .png, properties: [:])
                else { continue }
                let safe = c.email.replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: ":", with: "_")
                let name = i == 0 ? "\(safe).png" : "\(safe)-\(i + 1).png"
                if (try? png.write(to: dir.appendingPathComponent(name))) != nil { n += 1 }
            }
        }
        return n
    }

    static func saveQR(_ items: [IssuedConnection]) -> Int? {
        let p = NSOpenPanel()
        p.canChooseDirectories = true
        p.canChooseFiles = false
        p.canCreateDirectories = true
        p.prompt = L("access.export.saveHere")
        guard p.runModal() == .OK, let dir = p.url else { return nil }
        return writeQR(items, to: dir)
    }
}
