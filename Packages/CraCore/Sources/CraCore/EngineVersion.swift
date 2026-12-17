/// The engine's version as Settings, About, the Help menu and Diagnostics name it: "Chromium 158.0.8127.37".
public enum EngineVersion {
    public static func label(chromium: String) -> String {
        "Chromium \(chromium)"
    }

    /// Windows, which stays on CEF: "· CEF <version>" after the Chromium version (none when `cef` is empty).
    public static func label(chromium: String, cef: String, separator: String = " · ") -> String {
        cef.isEmpty ? label(chromium: chromium) : "\(label(chromium: chromium))\(separator)CEF \(cef)"
    }
}

/// Cra's version on one line, what a bug report's "Cra version" asks for: "Cra 0.1.45 (202611161908) · Chromium
/// 158.0.8127.37". A click on the version in Settings ▸ Advanced ▸ About copies it (GitHub #461). `engine` is
/// `EngineVersion.label`; an empty build (a copy without one) leaves its brackets out.
public enum CraVersion {
    public static func line(short: String, build: String, engine: String) -> String {
        let version = build.isEmpty ? "Cra \(short)" : "Cra \(short) (\(build))"
        return engine.isEmpty ? version : "\(version) · \(engine)"
    }

    /// Windows' About title and the line its click copies: Cra.exe's version (CraInfo.appLine:
    /// just "Cra" for a local build's 0.0.0), with the engine after it. Windows builds carry no
    /// build number.
    public static func windowsTitle(version: String?) -> String { CraInfo.appLine(version: version) }

    public static func windowsLine(version: String?, engine: String) -> String {
        let app = windowsTitle(version: version)
        return engine.isEmpty ? app : "\(app) · \(engine)"
    }
}
