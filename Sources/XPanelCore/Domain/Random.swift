import Foundation

func randomToken(_ n: Int, alphabet: String = "abcdefghijklmnopqrstuvwxyz0123456789") -> String {
    let chars = Array(alphabet)
    var g = SystemRandomNumberGenerator()
    return String((0..<n).map { _ in chars[Int.random(in: 0..<chars.count, using: &g)] })
}

private func randomBytes(_ n: Int) -> [UInt8] {
    var g = SystemRandomNumberGenerator()
    return (0..<n).map { _ in UInt8.random(in: .min ... .max, using: &g) }
}

func randomHex(_ bytes: Int) -> String {
    randomBytes(bytes).map { String(format: "%02x", $0) }.joined()
}

func randomBase64(_ bytes: Int) -> String {
    Data(randomBytes(bytes)).base64EncodedString()
}
