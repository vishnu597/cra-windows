import Foundation

/// A link that has already been escaped by a browser or a URL template. Raw search terms
/// and local filenames still need their own escaping before they become addresses.
public enum SerializedURL {
    public static func parse(_ address: String, relativeTo base: URL? = nil) -> URL? {
        guard let original = URL(string: address, relativeTo: base) else { return nil }
        guard original.relativeString != address else { return original.absoluteURL }

        // A literal | in Office's ofe|u| or [] in a query makes URL(string:) escape that
        // whole component again on macOS 27 (%20 becomes %2520, https: becomes https%3A).
        // Reading the bytes escapes just the stray characters. It also accepts bad ports
        // and can spell a host differently, so keep Foundation's validation and authority.
        guard let encoded = escapingStray(address, relativeTo: base),
              let repaired = URL(string: encoded, encodingInvalidCharacters: false),
              let before = URLComponents(url: original, resolvingAgainstBaseURL: true),
              let after = URLComponents(url: repaired, resolvingAgainstBaseURL: false),
              before.scheme != nil, before.scheme == after.scheme,
              before.encodedHost == after.encodedHost, before.port == after.port,
              before.percentEncodedUser == after.percentEncodedUser,
              before.percentEncodedPassword == after.percentEncodedPassword else { return original.absoluteURL }
        return repaired
    }

    /// The address with its stray characters escaped and its own escapes kept, made absolute against `base`.
    private static func escapingStray(_ address: String, relativeTo base: URL?) -> String? {
        #if canImport(Darwin)
        return URL(dataRepresentation: Data(address.utf8), relativeTo: base)?.absoluteString
        #else
        // swift-corelibs-foundation's dataRepresentation escapes the address's own % again, so escape by hand:
        // every byte outside RFC 3986's characters, and [ ] outside the host (an IPv6 literal keeps them).
        let allowed = Set("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~!$&'()*+,;=:@/?#%".utf8)
        let bytes = Array(address.utf8)
        var hostRange = 0..<0
        if let colon = bytes.firstIndex(of: UInt8(ascii: ":")), bytes[(colon + 1)...].starts(with: Array("//".utf8)) {
            let start = colon + 3
            let end = bytes[start...].firstIndex { "/?#".utf8.contains($0) } ?? bytes.count
            hostRange = start..<end
        }
        var out = ""
        var seenHash = false
        for (i, b) in bytes.enumerated() {
            let bracket = b == UInt8(ascii: "[") || b == UInt8(ascii: "]")
            let secondHash = b == UInt8(ascii: "#") && seenHash
            if b == UInt8(ascii: "#") { seenHash = true }
            if (allowed.contains(b) && !secondHash) || (bracket && hostRange.contains(i)) {
                out.unicodeScalars.append(Unicode.Scalar(b))
            } else {
                out += String(format: "%%%02X", b)
            }
        }
        return URL(string: out, relativeTo: base)?.absoluteString
        #endif
    }
}
