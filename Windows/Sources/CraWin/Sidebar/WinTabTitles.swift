import CraCore
import Foundation
import UWP
import WinAppSDK
import WindowsFoundation
import WinUI

/// One board per sidebar font. Tab IDs survive a sidebar rebuild. The labels
/// are held only while their rows are part of this build.
@MainActor
final class WinTabTitles {
    private struct Row {
        let name: TextBlock
        let button: Button
        let page: String
        let title: String
        let reserved: Double
    }

    private var rows: [UUID: Row] = [:]
    private var previous: Set<UUID> = []
    private var board: ResponsiveTitleBoard<UUID>?
    private var timer: WinAppSDK.DispatcherQueueTimer?
    private var size = 0.0
    private var now: Double { ProcessInfo.processInfo.systemUptime }

    func begin(enabled: Bool, fontSize: Double, bold: Bool) {
        try? timer?.stop()
        timer = nil
        previous = Set(rows.keys)
        rows.removeAll(keepingCapacity: true)
        guard enabled else { board = nil; return }
        guard board == nil || size != fontSize else { return }
        size = fontSize
        let sample = UI.text("", size: fontSize, trimmed: false)
        if bold { sample.fontWeight = UWP.FontWeight(weight: 600) }
        var widths: [String: Double] = [:]
        board = ResponsiveTitleBoard { text in
            if let known = widths[text] { return known }
            sample.text = text
            try? sample.measure(WindowsFoundation.Size(width: .infinity, height: .infinity))
            let result = Double(sample.desiredSize.width)
            if widths.count >= 1024 { widths.removeAll(keepingCapacity: true) }
            widths[text] = result
            return result
        }
    }

    func bind(_ id: UUID, title: String, page: String, name: TextBlock, button: Button, reserved: Double) {
        guard board != nil, !title.isEmpty, title.utf8.count <= 2048 else { return }
        rows[id] = Row(name: name, button: button, page: page, title: title, reserved: reserved)
        try? AutomationProperties.setName(button, title)
        button.sizeChanged.addHandler { [weak self, weak button] _, _ in
            guard let self, let button, self.rows[id]?.button === button else { return }
            self.layout(id)
        }
    }

    func end() {
        for id in previous where rows[id] == nil { board?.forget(id) }
        previous = []
    }

    private func layout(_ id: UUID) {
        guard let row = rows[id], row.button.actualWidth > 0 else { return }
        let padding = row.button.padding
        let width = max(0, row.button.actualWidth - padding.left - padding.right - row.reserved)
        row.name.maxWidth = width
        let time = now
        row.name.text = board?.show(id, title: row.title, page: row.page, width: width, now: time) ?? row.title
        schedule(after: 0.016)
    }

    private func schedule(after seconds: Double) {
        try? timer?.stop()
        guard let tick = try? WinAppSDK.DispatcherQueue.getForCurrentThread()?.createTimer() else { return }
        tick.isRepeating = false
        tick.interval = TimeSpan(duration: Int64(max(0.01, seconds) * 10_000_000))
        tick.tick.addHandler { [weak self] _, _ in
            self?.timer = nil
            self?.advance()
        }
        timer = tick
        try? tick.start()
    }

    private func advance() {
        // Don't hold up the message pump for a restored space with many rows.
        for _ in 0..<8 {
            let time = now
            guard let step = board?.step(now: time) else { return }
            switch step {
            case .ask(let question):
                guard let measure = board?.measure else { return }
                let answer = CompactTabTitle.answer(for: question.key, measure: measure)
                board?.answered(question, with: answer)
            case .change(let edits):
                for (id, value) in edits { rows[id]?.name.text = value }
            case .sleep(let until):
                schedule(after: until - time)
                return
            case .wait:
                return
            }
        }
        schedule(after: 0.016)
    }
}
