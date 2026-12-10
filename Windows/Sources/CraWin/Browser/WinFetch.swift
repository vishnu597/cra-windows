import CraCEFWin
import Foundation

/// A GET with a profile's own cookies (the Mac's CraCEFRuntime.fetchURL): Gmail's preview reads
/// the inbox's Atom feed with the space's sign-in this way. `completion` gets the HTTP status (0
/// when no answer came) and the body, once, on the main thread.
enum WinFetch {
    private final class Call {
        let completion: @MainActor (Int, String) -> Void
        init(_ completion: @escaping @MainActor (Int, String) -> Void) { self.completion = completion }
    }

    static func get(_ url: String, profilePath: String?, completion: @escaping @MainActor (Int, String) -> Void) {
        let box = Unmanaged.passRetained(Call(completion)).toOpaque()
        let done: CraFetchResult = { context, status, body, length in
            guard let context else { return }
            let call = Unmanaged<Call>.fromOpaque(context).takeRetainedValue()
            let text = body.map { String(decoding: UnsafeRawBufferPointer(start: $0, count: length), as: UTF8.self) } ?? ""
            onMain { call.completion(Int(status), text) }
        }
        url.withCString { u in
            if let profilePath {
                profilePath.withCString { p in cra_fetch_url(u, p, box, done) }
            } else {
                cra_fetch_url(u, nil, box, done)
            }
        }
    }
}
