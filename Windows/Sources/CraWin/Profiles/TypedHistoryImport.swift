import CraCore
import Foundation
import WinAppSDK

extension SidebarStore {
    /// Both import cards call this after apply: what was typed in `source`'s address bar comes into
    /// history (Chromium's History typed counts, #809; Firefox's and Zen's typed visits, #1341), with
    /// the pages visited there last, without a typed count (`ImportedVisitHistory`, #1761).
    /// Histories are read from temporary SQLite copies away from WinUI; its DispatcherQueue, rather
    /// than Foundation's RunLoop, delivers adoption.
    func importTypedHistory(from source: WindowsImportSource, in folders: WindowsImportSource.Folders,
                            sources: [ImportHistorySource], dispatcher: WinAppSDK.DispatcherQueue) {
        guard !sources.isEmpty else { return }
        let queue = UncheckedSendable(value: dispatcher)
        let read = UncheckedSendable(value: (source, folders))
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let (source, folders) = read.value
            let batches = source.typedHistory(in: folders, sources: sources, sqlite: SQLiteSnapshot.reader())
            _ = try? queue.value.tryEnqueue { [weak self] in
                onMain { _ = self?.adoptTypedHistory(batches) }
            }
        }
    }
}

@MainActor
extension WebPage {
    /// Let the command bar follow individual removals in History, including grouped visits.
    /// Query a snapshot off the UI thread, then adopt the result on the owning WinUI queue.
    func watchDeletedPages(in store: SidebarStore, dispatcher: WinAppSDK.DispatcherQueue) {
        guard !isClosed, !isIncognito, DeletedHistoryPages.watches(currentURL) else { return }
        sendDevToolsMethod("Runtime.evaluate", params: DeletedHistoryPages.watchParams) { [weak self, weak store] reply, _ in
            guard let self, let store, let urls = DeletedHistoryPages.urls(in: reply) else { return }
            let queue = UncheckedSendable(value: dispatcher)
            store.forgetPagesDeletedInHistory(urls, profilePath: self.profilePath, readVisits: { urls, file in
                guard let db = SQLiteSnapshot(copying: file) else { return nil }
                var visits: [String: DeletedHistoryPages.Visits] = [:]
                for url in urls {
                    guard let rows = db.completeRows(DeletedHistoryPages.query(url)) else { return nil }
                    visits[url] = DeletedHistoryPages.visits(rows.first)
                }
                return visits
            }, deliver: { work in
                _ = try? queue.value.tryEnqueue { onMain { work() } }
            })
            self.watchDeletedPages(in: store, dispatcher: dispatcher)
        }
    }
}
