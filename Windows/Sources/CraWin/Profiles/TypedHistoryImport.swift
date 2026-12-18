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
