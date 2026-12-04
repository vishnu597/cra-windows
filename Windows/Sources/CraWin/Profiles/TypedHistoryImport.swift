import CraCore
import Foundation
import WinAppSDK

extension SidebarStore {
    /// Both import cards call this after apply. Histories are read from temporary SQLite copies
    /// away from WinUI; its DispatcherQueue, rather than Foundation's RunLoop, delivers adoption.
    func importTypedHistory(userData: URL, sources: [ImportHistorySource], dispatcher: WinAppSDK.DispatcherQueue) {
        guard !sources.isEmpty else { return }
        let queue = UncheckedSendable(value: dispatcher)
        DispatchQueue.global(qos: .utility).async { [weak self] in
            let batches = ImportedTypedHistory.read(userData: userData, sources: sources, sqlite: SQLiteSnapshot.reader())
            _ = try? queue.value.tryEnqueue { [weak self] in
                onMain { _ = self?.adoptTypedHistory(batches) }
            }
        }
    }
}
