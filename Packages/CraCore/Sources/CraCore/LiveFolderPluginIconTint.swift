import Foundation

/// A live folder plugin's icon in one colour, as the Mac draws it (a template image tinted with the row's
/// glyph colour). Windows loads SVG as it is, with no tint, so the colour goes into the file: every fill
/// and stroke that isn't `none` takes it, and the root's fill does too, which paths without one inherit.
public enum LiveFolderPluginIconTint {
    /// `hex` is `#RRGGBB`.
    public static func svg(_ text: String, hex: String) -> String {
        var out = text
        for attribute in ["fill", "stroke"] {
            out = replacingValues(of: attribute, in: out, with: hex)
        }
        guard let open = out.range(of: "<svg") else { return out }
        let tagEnd = out[open.upperBound...].firstIndex(of: ">") ?? out.endIndex
        if out[open.upperBound..<tagEnd].range(of: " fill=") == nil {
            out.insert(contentsOf: " fill=\"\(hex)\"", at: open.upperBound)
        }
        return out
    }

    /// `name="value"` (or with single quotes) everywhere, `none` kept.
    private static func replacingValues(of name: String, in text: String, with hex: String) -> String {
        var out = ""
        var rest = Substring(text)
        while let found = rest.range(of: " \(name)=") {
            out += rest[..<found.upperBound]
            rest = rest[found.upperBound...]
            guard let quote = rest.first, quote == "\"" || quote == "'",
                  let close = rest.dropFirst().firstIndex(of: quote) else { continue }
            let value = rest[rest.index(after: rest.startIndex)..<close]
            out += "\(quote)\(value == "none" ? String(value) : hex)\(quote)"
            rest = rest[rest.index(after: close)...]
        }
        return out + rest
    }
}
