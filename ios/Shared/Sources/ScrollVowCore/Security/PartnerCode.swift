import CryptoKit
import Foundation

/// Time-based one-time codes (RFC 6238, HMAC-SHA1, 30 seconds, 6 digits):
/// the codes any authenticator app shows.
///
/// VowPartner uses them so that an accountability partner can approve a
/// change from anywhere, without a server, an account or ScrollVow on their
/// own phone: they add ScrollVow's secret to their authenticator app once,
/// in person, and read the current code when asked.
enum PartnerCode {
    static let digits = 6
    static let period: TimeInterval = 30
    static let secretLength = 20
    /// Codes one step either side of now are accepted, for clocks that
    /// disagree by up to 30 seconds.
    static let window: Int64 = 1

    static func randomSecret() -> Data {
        var generator = SystemRandomNumberGenerator()
        return Data((0..<secretLength).map { _ in UInt8.random(in: UInt8.min...UInt8.max, using: &generator) })
    }

    static func counter(at date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 / period).rounded(.down))
    }

    /// The code for one time step (RFC 4226 dynamic truncation).
    static func code(secret: Data, counter: Int64) -> String {
        var bigEndian = UInt64(bitPattern: counter).bigEndian
        let message = withUnsafeBytes(of: &bigEndian) { Data($0) }
        let mac = Data(HMAC<Insecure.SHA1>.authenticationCode(for: message, using: SymmetricKey(data: secret)))
        let offset = Int(mac[mac.count - 1] & 0x0f)
        let value = (UInt32(mac[offset] & 0x7f) << 24)
            | (UInt32(mac[offset + 1]) << 16)
            | (UInt32(mac[offset + 2]) << 8)
            | UInt32(mac[offset + 3])
        let modulus: UInt32 = 1_000_000
        let text = String(value % modulus)
        return String(repeating: "0", count: digits - text.count) + text
    }

    /// The time step [candidate] belongs to, within the window around
    /// [date], and above [after] so that no code is accepted twice.
    static func matchingCounter(_ candidate: String, secret: Data, at date: Date, after: Int64?) -> Int64? {
        let trimmed = candidate.filter { !$0.isWhitespace }
        guard trimmed.count == digits, trimmed.allSatisfy({ $0.isASCII && $0.isNumber }) else { return nil }
        let now = counter(at: date)
        var found: Int64?
        // Every step is checked, so the time taken does not say which matched.
        for step in (now - window)...(now + window) {
            let expected = code(secret: secret, counter: step)
            let matches = PinHasher.constantTimeEquals(Data(expected.utf8), Data(trimmed.utf8))
            if matches, found == nil, step > (after ?? Int64.min) { found = step }
        }
        return found
    }

    // MARK: Base32 and the otpauth link

    private static let alphabet = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZ234567")

    static func base32(_ data: Data) -> String {
        var output = ""
        var buffer: UInt32 = 0
        var bits = 0
        for byte in data {
            buffer = (buffer << 8) | UInt32(byte)
            bits += 8
            while bits >= 5 {
                output.append(alphabet[Int((buffer >> UInt32(bits - 5)) & 31)])
                bits -= 5
            }
        }
        if bits > 0 {
            output.append(alphabet[Int((buffer << UInt32(5 - bits)) & 31)])
        }
        return output
    }

    /// The secret in groups of four, for typing into an authenticator app.
    static func grouped(_ data: Data) -> String {
        let text = Array(base32(data))
        return stride(from: 0, to: text.count, by: 4)
            .map { String(text[$0..<min($0 + 4, text.count)]) }
            .joined(separator: " ")
    }

    /// The link an authenticator app reads from a QR code.
    static func provisioningURI(secret: Data) -> String {
        "otpauth://totp/ScrollVow:Accountability%20partner?secret=\(base32(secret))"
            + "&issuer=ScrollVow&algorithm=SHA1&digits=\(digits)&period=\(Int(period))"
    }
}
