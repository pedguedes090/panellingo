import CryptoKit
import Foundation

/// SHA-256 in lowercase hex, the same digest the server uses for `images.hash`
/// (`hashlib.sha256(image_bytes).hexdigest()`).
public enum ContentHasher {
    public static func sha256Hex(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    public static func sha256Hex(_ text: String) -> String {
        sha256Hex(Data(text.utf8))
    }
}
