import CraCEFWin
import CraCore
import Foundation
import WinAppSDK

/// One live folder plugin call (the Mac's LiveFolderPluginStore.invoke and LiveFolderPluginProcess):
/// CraPluginHost.exe, next to Cra.exe, runs it with QuickJS in its sandbox (cra_plugin_host_start),
/// and this side speaks CraCore's LiveFolderPluginTransport with it on a thread of its own. Each
/// session request the plugin makes is checked there, then made on the main thread with the
/// folder's profile (cra_session_fetch), following redirects one hop at a time inside the folder's
/// origins as the Mac does. The call ends after 30 s whatever the plugin is doing.
enum LiveFolderPluginRunner {
    static var executable: String? {
        LaunchAtLogin.executablePath.map { path in
            let folder = path[..<(path.lastIndex(where: { $0 == "\\" || $0 == "/" }) ?? path.endIndex)]
            return String(folder) + "\\CraPluginHost.exe"
        }
    }

    /// The host's pipe and each session request block their thread until the answer comes: a queue
    /// of their own, as on the Mac.
    private static let queue = DispatchQueue(label: "cra.live-folder-plugins", qos: .utility, attributes: .concurrent)

    /// Runs `method` of the plugin `script` with `input` (JSON); `completion` gets the result's JSON
    /// or the error, on the main thread. `isCurrent` is asked before each session request: a folder
    /// gone or changed meanwhile gets no more pages.
    @MainActor
    static func invoke(script: String, method: String, input: Data, origins: [LiveFolderSessionOrigin], profilePath: String?,
                       timeout: TimeInterval = 30, isCurrent: @escaping @MainActor () -> Bool = { true },
                       completion: @escaping @MainActor (Result<Data, Error>) -> Void) {
        let main = UncheckedSendable(value: (try? WinAppSDK.DispatcherQueue.getForCurrentThread()) ?? nil)
        let current = UncheckedSendable(value: isCurrent)
        let done = UncheckedSendable(value: completion)
        queue.async {
            let result = Result {
                try run(script: script, method: method, input: input, origins: origins, timeout: timeout) { request in
                    try fetch(request, origins: origins, profilePath: profilePath, main: main.value, isCurrent: current.value)
                }
            }
            _ = try? main.value?.tryEnqueue { onMain { done.value(result) } }
        }
    }

    private static func run(script: String, method: String, input: Data, origins: [LiveFolderSessionOrigin],
                            timeout: TimeInterval,
                            fetch: (LiveFolderPluginRequest) throws -> LiveFolderPluginResponse) throws -> Data {
        guard let executable else { throw LiveFolderPluginError.executionFailed("Cra's folder could not be read") }
        var message = [CChar](repeating: 0, count: 512)
        guard let host = executable.withCString({ cra_plugin_host_start($0, &message, message.count) }) else {
            throw LiveFolderPluginError.executionFailed(String(cString: message))
        }
        let box = UncheckedSendable(value: host)
        let watchdog = DispatchWorkItem { cra_plugin_host_kill(box.value) }
        DispatchQueue.global().asyncAfter(deadline: .now() + timeout, execute: watchdog)
        defer {
            watchdog.cancel()
            cra_plugin_host_close(host)
        }
        var transport = LiveFolderPluginTransport(origins: origins)
        try write(LiveFolderPluginTransport.invocation(script: script, method: method, input: input), to: host)
        while true {
            var raw: UnsafeMutablePointer<CChar>?
            let length = cra_plugin_host_read_line(host, &raw, LiveFolderPluginTransport.maxLineBytes)
            defer { cra_plugin_host_free_line(raw) }
            guard length >= 0, let raw else {
                throw LiveFolderPluginError.executionFailed(length == -2 ? "Plugin message exceeds the size limit"
                                                            : stopped(host))
            }
            let line = Data(bytes: raw, count: Int(length))
            switch transport.read(line: line) {
            case .result(let data): return data
            case .failed(let error): throw error
            case .fetch(let request): try write(transport.reply(fetch(request)), to: host)
            }
        }
    }

    private static func write(_ data: Data, to host: OpaquePointer) throws {
        let ok = data.withUnsafeBytes { bytes in
            cra_plugin_host_write(host, bytes.baseAddress?.assumingMemoryBound(to: CChar.self), bytes.count)
        }
        guard ok != 0 else { throw LiveFolderPluginError.executionFailed(stopped(host)) }
    }

    /// The host ended (or the watchdog ended it) without a result; its exit code says why, in the log
    /// and in Settings ▸ Extensions (0xC0000135: a DLL the sandbox can't load).
    private static func stopped(_ host: OpaquePointer) -> String {
        let code = cra_plugin_host_exit_code(host)
        let text = "Plugin stopped before returning a result (crash or timeout, exit 0x\(String(code, radix: 16, uppercase: true)))"
        print("Cra: \(text)")
        return text
    }

    /// The Mac's fetch: each hop's address must be inside the origins (else 401, as on the Mac), at
    /// most 10 hops.
    private static func fetch(_ request: LiveFolderPluginRequest, origins: [LiveFolderSessionOrigin], profilePath: String?,
                              main: WinAppSDK.DispatcherQueue?, isCurrent: @escaping @MainActor () -> Bool) throws -> LiveFolderPluginResponse {
        let headers = (request.headers ?? [:]).map { "\($0.key): \($0.value)" }.joined(separator: "\n")
        var address = request.url
        for _ in 0..<10 {
            guard let url = URL(string: address), origins.contains(where: { $0.permits(url) }) else {
                return LiveFolderPluginResponse(status: 401, url: request.url, body: "")
            }
            let pending = SessionAnswer()
            let target = address
            let asked = try? main?.tryEnqueue {
                onMain {
                    guard isCurrent() else { return pending.resolve(.init(status: 0, url: target, body: ""), next: nil) }
                    SessionFetch.get(target, headers: headers, profilePath: profilePath) { status, final, location, body in
                        pending.resolve(.init(status: status, url: final, body: body),
                                        next: LiveFolderPluginTransport.redirect(from: final, location: location))
                    }
                }
            }
            guard asked == true else { throw LiveFolderPluginError.executionFailed("Session request could not start") }
            let (response, next) = try pending.wait()
            if (300..<400).contains(response.status), let next {
                address = next
                continue
            }
            return response
        }
        throw LiveFolderPluginError.executionFailed("Too many session redirects")
    }
}

/// cra_session_fetch from Swift: `completion` gets the status, the address that answered, a
/// redirect's Location and the body, once, on the main thread.
enum SessionFetch {
    private final class Call {
        let completion: @MainActor (Int, String, String?, String) -> Void
        init(_ completion: @escaping @MainActor (Int, String, String?, String) -> Void) { self.completion = completion }
    }

    @MainActor
    static func get(_ url: String, headers: String, profilePath: String?,
                    completion: @escaping @MainActor (Int, String, String?, String) -> Void) {
        let box = Unmanaged.passRetained(Call(completion)).toOpaque()
        let done: CraSessionFetchResult = { context, status, final, location, body, length in
            guard let context else { return }
            let call = Unmanaged<Call>.fromOpaque(context).takeRetainedValue()
            let text = body.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: length), as: UTF8.self) } ?? ""
            let answered = final.map { String(cString: $0) } ?? ""
            let next = location.map { String(cString: $0) }
            onMain { call.completion(Int(status), answered, next, text) }
        }
        url.withCString { u in
            headers.withCString { h in
                if let profilePath {
                    profilePath.withCString { p in cra_session_fetch(u, h, p, box, done) }
                } else {
                    cra_session_fetch(u, h, nil, box, done)
                }
            }
        }
    }
}

/// A session answer handed from the main thread to the plugin's thread (the Mac's PluginSessionResponse).
private final class SessionAnswer: @unchecked Sendable {
    private let lock = NSLock()
    private let ready = DispatchSemaphore(value: 0)
    private var answer: (LiveFolderPluginResponse, String?)?

    func resolve(_ response: LiveFolderPluginResponse, next: String?) {
        lock.lock()
        answer = (response, next)
        lock.unlock()
        ready.signal()
    }

    func wait() throws -> (LiveFolderPluginResponse, String?) {
        guard ready.wait(timeout: .now() + 40) == .success else {
            throw LiveFolderPluginError.executionFailed("Session request timed out")
        }
        lock.lock()
        defer { lock.unlock() }
        guard let answer else { throw LiveFolderPluginError.executionFailed("Missing session response") }
        return answer
    }
}
