#if canImport(CoreGraphics)
import CoreGraphics
#endif
import CraCore
import Foundation
import Testing

/// Which layout a split shows (a row, Links ▸ "Show four panes as a grid", Links ▸ "Stack panes in a split"), its
/// frames with y from the top (Windows) and its divider drags, as Windows' split host reads them.
@MainActor
struct SplitArrangementTests {
    let a = UUID(), b = UUID(), c = UUID(), d = UUID()
    let area = CGSize(width: 1200, height: 800)

    func geometry(_ ids: [UUID], _ orientation: SplitOrientation = .horizontal) -> SplitArrangement.Geometry {
        SplitArrangement.Geometry(ids: ids, orientation: orientation, size: area, scale: 1, flipped: true)
    }

    /// "x,y,wxh" per pane.
    func frames(_ arrangement: SplitArrangement, _ g: SplitArrangement.Geometry) -> [String] {
        let result = arrangement.layout(g)
        return g.ids.map { id in
            let f = result.frames[id]!
            return "\(Int(f.minX)),\(Int(f.minY)),\(Int(f.width))x\(Int(f.height))"
        }
    }

    @Test func stacksWinOverTheGridAndTheGridOverARow() {
        var data = SplitData()
        data.stacks = SplitStacks(lines: [[a, c], [b, d]])
        #expect(SplitArrangement.of(ids: [a, c, b, d], split: data, grid: true, stacks: true).isStacked)
        // Stacks switched off: the grid shows them, with four panes and the grid on.
        #expect(SplitArrangement.of(ids: [a, c, b, d], split: data, grid: true, stacks: false).isGrid)
        #expect(SplitArrangement.of(ids: [a, c, b, d], split: data, grid: false, stacks: false).isRow)
        // Three panes never make a grid.
        #expect(SplitArrangement.of(ids: [a, b, c], split: SplitData(), grid: true, stacks: true).isRow)
        // Lines of one pane each are Arc's row.
        data.stacks = SplitStacks(lines: [[a], [b]])
        #expect(SplitArrangement.of(ids: [a, b], split: data, grid: true, stacks: true).isRow)
    }

    @Test func aRowKeepsItsStoredWidths() {
        var data = SplitData()
        data.widthFactors = [a: 0.3, b: 0.7]
        let row = SplitArrangement.of(ids: [a, b], split: data, grid: false, stacks: true)
        #expect(frames(row, geometry([a, b])) == ["0,0,357x800", "367,0,833x800"])
    }

    /// Flipped (y down), the first stacked pane is the top one, as AppKit draws it at its top.
    @Test func stackedPanesStartAtTheTopWithYDown() {
        var data = SplitData()
        data.stacks = SplitStacks(lines: [[a, c], [b]])
        let stacks = SplitArrangement.of(ids: [a, c, b], split: data, grid: false, stacks: true)
        #expect(frames(stacks, geometry([a, c, b])) == ["0,0,595x395", "0,405,595x395", "605,0,595x800"])
        #expect(frames(stacks, geometry([a, c, b], .vertical)) == ["0,0,595x395", "605,0,595x395", "0,405,1200x395"])
        // The gaps are mirrored too: the one between the stacked panes sits under the first.
        let gaps = stacks.layout(geometry([a, c, b])).gaps.map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width))x\(Int($0.height))" }
        #expect(gaps.contains("0,395,595x10"))
    }

    @Test func fourPanesAsAGridTwoByTwo() {
        let grid = SplitArrangement.of(ids: [a, b, c, d], split: SplitData(), grid: true, stacks: true)
        #expect(frames(grid, geometry([a, b, c, d])) == ["0,0,595x395", "605,0,595x395", "0,405,595x395", "605,405,595x395"])
        // One divider between the rows, one between the columns: the cursor follows each one's axis.
        let g = geometry([a, b, c, d])
        let axes = (0..<2).compactMap { grid.axis(divider: $0, in: g) }
        #expect(Set(axes) == [.horizontal, .vertical])
    }

    /// A drag down on the divider between stacked panes grows the top one: the delta is the pointer's move down.
    @Test func draggingAStackedDividerDownGrowsTheTopPane() throws {
        var data = SplitData()
        data.stacks = SplitStacks(lines: [[a, c], [b]])
        let g = geometry([a, c, b])
        let stacks = SplitArrangement.of(ids: [a, c, b], split: data, grid: false, stacks: true)
        let result = stacks.layout(g)
        let index = try #require(result.dividers.firstIndex { $0.line == 0 })
        let moved = try #require(stacks.dragging(divider: index, by: 100, in: g))
        let after = moved.arrangement.layout(g)
        #expect(Int(after.frames[a]!.height) == 495)
        #expect(Int(after.frames[c]!.minY) == 505)
        #expect(!moved.snapped)
    }

    @Test func aGridDragMovesOneAxisAndADoubleClickEvensIt() throws {
        let g = geometry([a, b, c, d])
        let grid = SplitArrangement.grid(SplitGridFactors())
        let result = grid.layout(g)
        let column = try #require(result.dividers.firstIndex { $0.axis == .horizontal })
        let moved = try #require(grid.dragging(divider: column, by: 200, in: g))
        guard case .grid(let factors) = moved.arrangement else { Issue.record("not a grid"); return }
        #expect(factors.columns.count == 2 && factors.rows.isEmpty)
        #expect(Int(moved.arrangement.layout(g).frames[a]!.width) == 795)
        #expect(moved.arrangement.evened(ids: g.ids) == .grid(SplitGridFactors()))
        #expect(grid.dragging(divider: 9, by: 10, in: g) == nil)
    }

    @Test func doubleClickKeepsTheThirdPaneAndTheOtherGridAxis() throws {
        let g = geometry([a, b, c])
        let row = SplitArrangement.row([a: 0.2, b: 0.4, c: 0.4])
        let equal = try #require(row.dragging(divider: 0, by: nil, in: g))
        let before = row.layout(g).frames, after = equal.arrangement.layout(g).frames
        #expect(after[a]?.width == after[b]?.width)
        #expect(after[c] == before[c])
        #expect(row.dragging(divider: 3, by: nil, in: g) == nil)

        let four = geometry([a, b, c, d])
        var factors = SplitGridFactors()
        factors.rows = [0.4, 0.6]
        factors.columns = [0.7, 0.3]
        let grid = SplitArrangement.grid(factors)
        let divider = try #require(grid.layout(four).dividers.firstIndex { $0.axis == .horizontal })
        let reset = try #require(grid.dragging(divider: divider, by: nil, in: four))
        guard case .grid(let changed) = reset.arrangement else { Issue.record("expected a grid"); return }
        #expect(changed.columns == [0.5, 0.5])
        #expect(changed.rows == factors.rows)
    }

    @Test func topLeftCoordinatesPreviewTheSameDropThatTheSplitSaves() throws {
        let g = geometry([a, b])
        let data = SplitData()
        var move = try #require(SplitPaneMove(pane: a, data: data, geometry: g, stacking: true, grid: false,
                                              start: CGPoint(x: 220, y: 12)))
        #expect(move.preview(from: data, in: g) == nil)
        let crossed = move.move(to: CGPoint(x: 980, y: 400), in: g)
        #expect(crossed)
        #expect(move.target == .place(b))
        let flipped = move.move(to: CGPoint(x: 980, y: 796), in: g)
        #expect(flipped)
        let preview = try #require(move.preview(from: data, in: g))
        let drop = try #require(move.result(from: data))
        #expect(drop.data.orientation == .vertical)
        #expect(drop.children == [b, a])
        #expect(preview.frames == SplitArrangement.of(ids: drop.children, split: drop.data, grid: false, stacks: true)
            .layout(geometry(drop.children, .vertical)).frames)
        #expect(move.preview(from: data, in: geometry([a, b, c])) == nil)
        let outside = move.move(to: CGPoint(x: -80, y: 400), in: g)
        #expect(outside)
        #expect(move.result(from: data) == nil)
    }

    @Test func draggingAcrossThreePanesShiftsThemAndCanStackAtTheTop() throws {
        let g = geometry([a, b, c])
        let data = SplitData()
        var move = try #require(SplitPaneMove(pane: a, data: data, geometry: g, stacking: true, grid: false,
                                              start: CGPoint(x: 100, y: 15)))
        let crossed = move.move(to: CGPoint(x: 1050, y: 400), in: g)
        #expect(crossed)
        #expect(move.result(from: data)?.children == [b, c, a])
        let stacked = move.move(to: CGPoint(x: 1050, y: 20), in: g)
        #expect(stacked)
        let preview = try #require(move.preview(from: data, in: g))
        let first = try #require(preview.frames[a]), below = try #require(preview.frames[c])
        #expect(first.minX == below.minX)
        #expect(first.maxY < below.minY)
        #expect(data.stacks == nil)
    }

    @Test func aRowDragSnapsAtTheMiddle() throws {
        let g = geometry([a, b])
        let row = SplitArrangement.row([a: 0.3, b: 0.7])
        let moved = try #require(row.dragging(divider: 0, by: 238, in: g))
        #expect(moved.snapped)
        #expect(moved.arrangement.evened(ids: [a, b]) == .row([a: 0.5, b: 0.5]))
    }

    @Test func savingAnArrangementStoresItsKind() throws {
        let f = StoreFixture()
        f.store.settings.newTabsAtTop = false
        let t = (0..<4).map { f.store.createTab(url: "https://\($0).test/").id }
        let split = try #require(f.store.createSplit(with: t))
        f.store.saveSplitArrangement(split.id, .grid(SplitGridFactors(columns: [0.6, 0.4], rows: [])))
        #expect(f.store.item(split.id)?.split?.grid?.columns == [0.6, 0.4])
        f.store.saveSplitArrangement(split.id, .grid(SplitGridFactors()))
        #expect(f.store.item(split.id)?.split?.grid == nil)
        f.store.saveSplitArrangement(split.id, .row([t[0]: 0.4, t[1]: 0.2, t[2]: 0.2, t[3]: 0.2]))
        #expect(f.store.item(split.id)?.split?.widthFactors[t[0]] == 0.4)
    }

    /// A pane's split menu ▸ "One Left, Three Stacked": the pane whose menu it is takes the left, the others stack.
    @Test func applyingALayoutStacksThePanesAroundTheMainOne() throws {
        let f = StoreFixture()
        f.store.settings.newTabsAtTop = false
        let t = (0..<4).map { f.store.createTab(url: "https://\($0).test/").id }
        let split = try #require(f.store.createSplit(with: t))
        f.store.flipSplitOrientation(split.id)
        #expect(f.store.applySplitLayout(.mainLeft, main: t[2]))
        let data = try #require(f.store.item(split.id)?.split)
        #expect(data.orientation == .horizontal)
        #expect(data.stacks?.lines == [[t[2]], [t[0], t[1], t[3]]])
        #expect(f.store.item(split.id)?.children == [t[2], t[0], t[1], t[3]])
        #expect(SplitLayoutPreset.current(ids: f.store.item(split.id)!.children, orientation: data.orientation, stacks: data.stacks) == .mainLeft)
        #expect(!f.store.applySplitLayout(.rows, main: UUID()))
    }
}

/// The drop region a tab dragged over the panes opens, laid out with the split as it would be.
@MainActor
struct SplitArrangementPreviewTests {
    let a = UUID(), b = UUID(), c = UUID(), region = UUID()
    let area = CGSize(width: 1200, height: 800)

    func geometry(_ ids: [UUID]) -> SplitArrangement.Geometry {
        SplitArrangement.Geometry(ids: ids, orientation: .horizontal, size: area, scale: 1, flipped: true)
    }

    @Test func aStackDropSharesThePanesPlace() {
        let row = SplitArrangement.row([a: 0.5, b: 0.5])
        let (preview, g) = row.previewing(.stack(.init(index: 1, after: true)), region: region, in: geometry([a, b]), gridFactors: nil)
        #expect(preview.isStacked)
        #expect(g.ids == [a, b, region])
        let frames = preview.layout(g).frames
        // Under b, in b's column, each half its height.
        #expect(frames[region].map { "\(Int($0.minX)),\(Int($0.minY)),\(Int($0.width))x\(Int($0.height))" } == "605,405,595x395")
    }

    @Test func anInsertInAStackedSplitOpensALineOfItsOwn() {
        let stacks = SplitArrangement.stacks(SplitStacks(lines: [[a, c], [b]]))
        let (preview, g) = stacks.previewing(.insert(.init(index: 2, orientation: .horizontal)), region: region, in: geometry([a, c, b]), gridFactors: nil)
        guard case .stacks(let s) = preview else { Issue.record("not stacked"); return }
        #expect(s.lines == [[a, c], [region], [b]])
        #expect(g.ids == [a, c, region, b])
    }

    @Test func aFourthPaneMakesTheGridWhenItIsOn() {
        let third: CGFloat = 1.0 / 3
        let row = SplitArrangement.row([a: third, b: third, c: third])
        let insert = SplitDropProposal.Target.insert(.init(index: 3, orientation: .horizontal))
        let (grid, g) = row.previewing(insert, region: region, in: geometry([a, b, c]), gridFactors: SplitGridFactors())
        #expect(grid.isGrid && g.ids == [a, b, c, region])
        let (plain, _) = row.previewing(insert, region: region, in: geometry([a, b, c]), gridFactors: nil)
        #expect(plain.isRow)
        // A pane the drop replaces leaves the split as it is.
        let (same, sameG) = row.previewing(.replace(index: 0), region: region, in: geometry([a, b, c]), gridFactors: nil)
        #expect(same == row && sameG.ids == [a, b, c])
    }
}
