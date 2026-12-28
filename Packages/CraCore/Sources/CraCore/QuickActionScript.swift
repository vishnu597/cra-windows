import Foundation

/// A matched JavaScript Quick Action. The snippet is a function body, not a function the user has to declare.
public struct QuickActionInvocation: Equatable, Sendable {
    public let alias: String
    public let script: String
    public let args: [String]
    public let currentURL: String?

    public static let template = """
        // args: words after the alias. currentURL: the page URL, or null.
        // Return an HTTP(S) URL, or null to search normally.
        return null;
        """

    /// Only arguments and the current address cross the process boundary. Never inject either into source.
    public var input: Data? {
        var input: [String: Any] = ["args": args]
        if let currentURL { input["currentURL"] = currentURL }
        return try? JSONSerialization.data(withJSONObject: input)
    }

    public var hostScript: String {
        // Check the JavaScript type before JSON can turn boxed strings or objects with toJSON into strings.
        """
            return {run({ args, currentURL = null }) {
                const resolve = () => {
            \(script)
                };
                const result = resolve();
                return typeof result === "string" ? result : null;
            }};
            """
    }

    public static func resultURL(_ result: Data) -> String? {
        guard let value = try? JSONDecoder().decode(String.self, from: result), value.utf8.count <= 8192 else { return nil }
        return QuickActions.validURL(value)
    }

    #if os(macOS)
    /// The existing plugin host bounds execution and gives the snippet no page, file or network access.
    public func resolve(executable: URL, timeout: TimeInterval = 0.25) -> String? {
        guard let data = input, let result = try? LiveFolderPluginProcess.invokeQuickAction(
            executable: executable, script: hostScript, input: data, timeout: timeout) else { return nil }
        return Self.resultURL(result)
    }
    #endif
}
