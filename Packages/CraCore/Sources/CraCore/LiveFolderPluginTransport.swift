import Foundation

/// The Mac's plugin pipe protocol (LiveFolderPluginProcess) as steps, without the process: what the
/// Windows launcher writes to its QuickJS host (CraPluginHost.exe) and what each line it reads back
/// means. The checks are the Mac's: at most 200 session requests, only to the folder's origins,
/// none of the headers a session sets itself, responses under 4 MiB that end inside the origins.
public struct LiveFolderPluginTransport {
    public enum Step {
        /// The plugin asks for a page with the folder's session; answer with `reply`.
        case fetch(LiveFolderPluginRequest)
        /// The method's result, JSON.
        case result(Data)
        /// The plugin threw, or broke the protocol.
        case failed(LiveFolderPluginError)
    }

    /// "\r\n" is one Character, so `contains("\r")` misses it: look at the scalars.
    static func breaksLine(_ text: String) -> Bool {
        text.unicodeScalars.contains { $0 == "\r" || $0 == "\n" }
    }

    public static let maxRequests = 200
    public static let maxResponseBytes = 4 * 1024 * 1024
    public static let maxLineBytes = 8 * 1024 * 1024
    static let blockedHeaders: Set<String> = ["cookie", "authorization", "proxy-authorization", "host", "origin", "referer"]

    private let origins: [LiveFolderSessionOrigin]
    private(set) var requests = 0

    public init(origins: [LiveFolderSessionOrigin]) {
        self.origins = origins
    }

    /// The first line to the host: the script, the method and its input (JSON), with its line end.
    public static func invocation(script: String, method: String, input: Data) throws -> Data {
        let inputObject = try JSONSerialization.jsonObject(with: input, options: [.fragmentsAllowed])
        return try JSONSerialization.data(withJSONObject: ["script": script, "method": method, "input": inputObject]) + Data([10])
    }

    /// What one line from the host (without its line end) asks for.
    public mutating func read(line: Data) -> Step {
        guard line.count <= Self.maxLineBytes else { return .failed(Self.failure("Plugin message exceeds the size limit")) }
        guard let message = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = message["type"] as? String else { return .failed(Self.failure("Invalid plugin message")) }
        switch type {
        case "result":
            guard let json = message["json"] as? String else { return .failed(Self.failure("Missing plugin result")) }
            let data = Data(json.utf8)
            guard (try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])) != nil else {
                return .failed(Self.failure("Missing plugin result"))
            }
            return .result(data)
        case "error":
            return .failed(.pluginFailed(message["message"] as? String ?? "Plugin failed",
                                         message["state"] as? [String: String] ?? [:]))
        case "fetch":
            requests += 1
            guard requests <= Self.maxRequests, let json = message["request"] as? String,
                  let request = try? JSONDecoder().decode(LiveFolderPluginRequest.self, from: Data(json.utf8)) else {
                return .failed(Self.failure("Invalid plugin request"))
            }
            guard let url = URL(string: request.url), permits(url) else {
                return .failed(Self.failure("Plugin requested an origin without permission"))
            }
            guard (request.headers ?? [:]).allSatisfy({ key, value in
                !Self.blockedHeaders.contains(key.lowercased()) && !Self.breaksLine(key) && !Self.breaksLine(value)
            }) else { return .failed(Self.failure("Plugin supplied a restricted request header")) }
            return .fetch(request)
        default:
            return .failed(Self.failure("Unknown plugin message"))
        }
    }

    /// The line that answers a `.fetch`, with its line end.
    public func reply(_ response: LiveFolderPluginResponse) throws -> Data {
        guard response.body.utf8.count <= Self.maxResponseBytes else { throw Self.failure("Session response exceeds the size limit") }
        guard let final = URL(string: response.url), permits(final) else {
            throw Self.failure("Session response is outside the permitted origins")
        }
        return try JSONEncoder().encode(response) + Data([10])
    }

    public func permits(_ url: URL) -> Bool { origins.contains { $0.permits(url) } }

    /// Where a session request's redirect goes next (the Mac follows each hop itself, checking it):
    /// `location` against the address that answered, nil when there is none to follow.
    public static func redirect(from address: String, location: String?) -> String? {
        guard let location, !location.isEmpty, let base = URL(string: address),
              let next = URL(string: location, relativeTo: base)?.absoluteURL else { return nil }
        return next.absoluteString
    }

    private static func failure(_ message: String) -> LiveFolderPluginError { .executionFailed(message) }
}
