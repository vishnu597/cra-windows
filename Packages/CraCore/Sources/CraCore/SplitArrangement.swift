#if canImport(CoreGraphics)
import CoreGraphics
#endif
import Foundation

/// How a split's panes sit on screen, with the sizes a divider drag changes: Arc's one row or column
/// (`SplitPaneLayout`), the grid of Links ▸ "Show four panes as a grid" (`SplitGridLayout`), or the stacks of
/// Links ▸ "Stack panes in a split" (`SplitStackLayout`). The Mac's ShellView picks between them in the same order
/// (`showsStacks` before `showsGrid`); Windows' split host lays its panes out, drags its dividers and saves the
/// sizes through this, so both read one decision.
public enum SplitArrangement: Equatable {
    /// One row or column, each pane's share.
    case row([UUID: CGFloat])
    /// A grid, its column and row shares.
    case grid(SplitGridFactors)
    /// Lines of stacked panes, with their shares.
    case stacks(SplitStacks)

    /// What a split of `ids` (its children, in order) with `split`'s stored data shows, with Links ▸ "Show four
    /// panes as a grid" `grid` and "Stack panes in a split" `stacks`: stacks win, then the grid, else a row.
    public static func of(ids: [UUID], split: SplitData?, grid: Bool, stacks: Bool) -> SplitArrangement {
        if stacks, let s = split?.stacks, SplitStacks.applies(s, ids: ids, enabled: true) { return .stacks(s.pruned(to: ids)) }
        if SplitGridLayout.applies(panes: ids.count, enabled: grid) { return .grid(split?.grid ?? SplitGridFactors()) }
        return .row(SplitPaneLayout.normalizedFactors(ids: ids, stored: split?.widthFactors ?? [:]))
    }

    /// Where the split is laid out: its panes in order, its orientation, the area (points) and the screen's scale.
    /// `flipped`: y grows downward (Windows); frames and gaps are mirrored from AppKit's, so a stacked split's first
    /// pane is at the top either way, and a drag's delta along a vertical divider is the pointer's move downward.
    public struct Geometry: Equatable {
        public var ids: [UUID]
        public var orientation: SplitOrientation
        public var size: CGSize
        public var scale: CGFloat
        public var flipped: Bool
        public var fullscreenPane: UUID?

        public init(ids: [UUID], orientation: SplitOrientation, size: CGSize, scale: CGFloat = 2, flipped: Bool = false,
                    fullscreenPane: UUID? = nil) {
            self.ids = ids
            self.orientation = orientation
            self.size = size
            self.scale = scale
            self.flipped = flipped
            self.fullscreenPane = fullscreenPane
        }
    }

    public var isRow: Bool { if case .row = self { return true } else { return false } }
    public var isGrid: Bool { if case .grid = self { return true } else { return false } }
    public var isStacked: Bool { if case .stacks = self { return true } else { return false } }

    private func rowLayout(_ g: Geometry, factors: [UUID: CGFloat]) -> SplitPaneLayout {
        let n = CGFloat(max(1, g.ids.count))
        var layout = SplitPaneLayout(panes: g.ids.map { SplitPaneLayout.Pane(id: $0, factor: factors[$0] ?? 1 / n) },
                                     orientation: g.orientation, containerSize: g.size, backingScaleFactor: g.scale)
        layout.fullscreenPane = g.fullscreenPane
        return layout
    }

    private func gridLayout(_ g: Geometry, factors: SplitGridFactors) -> SplitGridLayout {
        var layout = SplitGridLayout(ids: g.ids, orientation: g.orientation, containerSize: g.size, factors: factors)
        layout.backingScaleFactor = g.scale
        layout.fullscreenPane = g.fullscreenPane
        return layout
    }

    private func stackLayout(_ g: Geometry, stacks: SplitStacks) -> SplitStackLayout {
        var layout = SplitStackLayout(ids: g.ids, stacks: stacks, orientation: g.orientation, containerSize: g.size)
        layout.backingScaleFactor = g.scale
        layout.fullscreenPane = g.fullscreenPane
        return layout
    }

    /// The panes' frames, the gaps between them and each gap's divider.
    public func layout(_ g: Geometry) -> SplitPaneLayout.Result {
        let result: SplitPaneLayout.Result
        switch self {
        case .row(let f): result = rowLayout(g, factors: f).compute()
        case .grid(let f): result = gridLayout(g, factors: f).compute()
        case .stacks(let s): result = stackLayout(g, stacks: s).compute()
        }
        return g.flipped ? Self.mirrored(result, height: g.size.height) : result
    }

    /// AppKit's result with y counted from the top.
    static func mirrored(_ result: SplitPaneLayout.Result, height: CGFloat) -> SplitPaneLayout.Result {
        func flip(_ r: CGRect) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }
        var out = result
        out.frames = result.frames.mapValues(flip)
        out.gaps = result.gaps.map(flip)
        return out
    }

    /// The arrangement after divider `index` (of `layout(g).dividers`) moved `delta` points from this one, with
    /// whether it snapped its two sides equal. A nil delta shares just the room on either side of
    /// this divider equally (double-click). A missing divider produces no change.
    public func dragging(divider index: Int, by delta: CGFloat?, in g: Geometry) -> (arrangement: SplitArrangement, snapped: Bool)? {
        switch self {
        case .row(let f):
            let layout = rowLayout(g, factors: f)
            guard index >= 0, index + 1 < g.ids.count else { return nil }
            let moved = layout.dragging(dividerAfter: index, by: delta)
            return (.row(moved.factors), moved.snapped)
        case .grid(let f):
            let layout = gridLayout(g, factors: f)
            let dividers = layout.compute().dividers
            guard dividers.indices.contains(index) else { return nil }
            let moved = layout.draggingSnap(dividers[index], by: delta)
            return (.grid(moved.factors), moved.snapped)
        case .stacks(let s):
            let layout = stackLayout(g, stacks: s)
            let dividers = layout.compute().dividers
            guard dividers.indices.contains(index) else { return nil }
            let moved = layout.draggingSnap(dividers[index], by: delta)
            return (.stacks(moved.stacks), moved.snapped)
        }
    }

    /// Every pane and line with an equal share for a full reset.
    public func evened(ids: [UUID]) -> SplitArrangement {
        switch self {
        case .row: return .row(SplitPaneLayout.normalizedFactors(ids: ids, stored: [:]))
        case .grid: return .grid(SplitGridFactors())
        case .stacks(let s): return .stacks(SplitStacks(lines: s.lines))
        }
    }

    /// The split with a drop's empty pane, `region`, where `target` would put the page (nil, or a pane it replaces:
    /// as it is), and the geometry to lay it out in, as the Mac's ShellView lays out its drop preview: stacked with a
    /// pane (a split without stacks gets one line per pane first), a line of its own in a stacked split, else a pane
    /// in the row, which a grid then takes when `gridFactors` is given (Links ▸ "Show four panes as a grid" on).
    public func previewing(_ target: SplitDropProposal.Target?, region: UUID, in g: Geometry,
                           gridFactors: SplitGridFactors?) -> (arrangement: SplitArrangement, geometry: Geometry) {
        let ids = g.ids
        var out = g
        var stacks: SplitStacks?
        if case .stacks(let s) = self { stacks = s }
        switch target {
        case .stack(let s)? where ids.indices.contains(s.index):
            let base = stacks ?? SplitStacks.lines(of: ids, widthFactors: rowFactors(ids: ids).mapValues { Double($0) })
            stacks = base.stacking(region, with: ids[s.index], after: s.after)
        case .insert(let i)? where stacks != nil:
            stacks = stacks?.insertingLine(region, at: stacks?.line(startingAt: i.index) ?? 0)
        default:
            break
        }
        if let stacks, stacks.isStacked {
            out.ids = stacks.order
            return (.stacks(stacks), out)
        }
        guard let insert = target?.insert else { return (self, g) }
        let factors = rowFactors(ids: ids)
        let n = CGFloat(max(1, ids.count))
        let panes = SplitDropProposal.panes(ids.map { SplitPaneLayout.Pane(id: $0, factor: factors[$0] ?? 1 / n) }, inserting: region, at: insert)
        out.ids = panes.map(\.id)
        out.orientation = insert.orientation
        if let gridFactors, SplitGridLayout.applies(panes: panes.count, enabled: true) { return (.grid(gridFactors), out) }
        return (.row(Dictionary(uniqueKeysWithValues: panes.map { ($0.id, $0.factor) })), out)
    }

    /// A row's shares, or equal ones for a grid or stacks.
    private func rowFactors(ids: [UUID]) -> [UUID: CGFloat] {
        if case .row(let f) = self { return f }
        return SplitPaneLayout.normalizedFactors(ids: ids, stored: [:])
    }

    /// The axis divider `index` moves along in `g` (a grid's and a stack's dividers run both ways), for the cursor.
    public func axis(divider index: Int, in g: Geometry) -> SplitOrientation? {
        let dividers = layout(g).dividers
        return dividers.indices.contains(index) ? dividers[index].axis : nil
    }
}

@MainActor
extension SidebarStore {
    /// Saves a split's sizes after a divider drag or a double-click: a row's widths, a grid's columns and rows (nil:
    /// equal again), or the stacks' shares, as the Mac's ShellView hands them to its window (`onPaneResizeEnded`,
    /// `onGridResizeEnded`, `onStacksResizeEnded`).
    public func saveSplitArrangement(_ splitID: UUID, _ arrangement: SplitArrangement) {
        switch arrangement {
        case .row(let f): setSplitWidthFactors(splitID, f.mapValues { Double($0) })
        case .grid(let f): setSplitGridFactors(splitID, f == SplitGridFactors() ? nil : f)
        case .stacks(let s): setSplitStacks(splitID, s)
        }
    }

    /// A layout from a pane's split menu (Links ▸ "Stack panes in a split", not in Arc): the split turns to the
    /// layout's orientation, its panes go in its lines with `main` the big one, and every line and pane starts with an
    /// equal share. The Mac's `MainWindowController.applySplitLayout` does the same.
    @discardableResult
    public func applySplitLayout(_ preset: SplitLayoutPreset, main: UUID) -> Bool {
        guard let split = splitContaining(main) else { return false }
        if split.split?.orientation != preset.orientation { flipSplitOrientation(split.id) }
        setSplitWidthFactors(split.id, [:])
        setSplitGridFactors(split.id, nil)
        setSplitStacks(split.id, preset.stacks(split.children, main: main))
        return true
    }
}
