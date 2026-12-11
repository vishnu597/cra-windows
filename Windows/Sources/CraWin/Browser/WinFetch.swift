import CraCEFWin
import Foundation

/// A GET with a profile's own cookies (the Mac's CraCEFRuntime.fetchURL): Gmail's preview reads
/// the inbox's Atom feed with the space's sign-in this way. `completion` gets the HTTP status (0
/// when no answer came) and the body, once, on the main thread.
enum WinFetch {
    private final class DataCall {
        let completion: @MainActor (Int, Data) -> Void
        init(_ completion: @escaping @MainActor (Int, Data) -> Void) { self.completion = completion }
    }

    static func get(_ url: String, profilePath: String?, completion: @escaping @MainActor (Int, String) -> Void) {
        getData(url, profilePath: profilePath) { status, data in completion(status, String(decoding: data, as: UTF8.self)) }
    }

    /// The same GET with the body as it came, for a file (the updater's installer).
    static func getData(_ url: String, profilePath: String?, completion: @escaping @MainActor (Int, Data) -> Void) {
        let box = Unmanaged.passRetained(DataCall(completion)).toOpaque()
        let done: CraFetchResult = { context, status, body, length in
            guard let context else { return }
            let call = Unmanaged<DataCall>.fromOpaque(context).takeRetainedValue()
            let data = body.map { Data(bytes: UnsafeRawPointer($0), count: length) } ?? Data()
            onMain { call.completion(Int(status), data) }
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
