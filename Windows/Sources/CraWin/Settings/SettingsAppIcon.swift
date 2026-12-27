import CraCore
import Foundation
import UWP
import WinUI

/// Settings ▸ General ▸ App icon, the Mac's Settings ▸ Icon (IconPane, #1399): the icon in use, large, above a row of
/// marks and a row of backgrounds that make it, every mark going with every background (`AppIconComposition`); then
/// the ready-made pictures, Arc's set (`AppIconChoice.readyMade`), and the user's own image with Choose Image… and
/// Remove. A pick goes on every open window at once (`WindowIcon.select`).
@MainActor
extension SettingsPanes {
    static func appIconCard(palette: SettingsPalette, owner: @escaping @MainActor () -> UInt,
                            syncs: inout [() -> Void]) -> UIElement {
        // Pictures decoded once a pane: a pick redraws both rows.
        var pictures: [String: WriteableBitmap] = [:]
        func picture(_ id: String) -> WriteableBitmap? {
            let key = id == AppIconChoice.customID ? id : WindowIcon.shownID(id) + (AppIconComposition.halves(of: id) == nil ? "" : "|auto")
            if let bitmap = pictures[key] { return bitmap }
            func pixels(_ id: String) -> Pixels? {
                guard let file = WindowIcon.pictureFile(id), let data = try? Data(contentsOf: file) else { return nil }
                return Pixels.decode(data, side: 128)
            }
            let made: Pixels?
            if id == AppIconChoice.customID {
                made = WindowIcon.customPicture(side: 128)
            } else if let halves = AppIconComposition.halves(of: id), let light = pixels(halves.light), let dark = pixels(halves.dark) {
                // An Auto tile: the left half its icon in Light, the right half in Dark, as on the Mac.
                made = AppIconChoice.halved(light: light.bgra, dark: dark.bgra, width: light.width)
                    .map { Pixels(width: light.width, height: light.height, bgra: $0) }
            } else {
                made = pixels(id)
            }
            let bitmap = made?.bitmap()
            if let bitmap { pictures[key] = bitmap }
            return bitmap
        }

        // A tile: the picture in a ring (the accent once picked), its name under it.
        func tile(name: String, label: String, id: String, selected: Bool, side: Double, pick: @escaping @MainActor () -> Void) -> StackPanel {
            let tile = StackPanel()
            tile.orientation = .vertical
            tile.spacing = 4
            tile.background = UI.clear
            let ring = Border()
            ring.width = side + 12
            ring.height = side + 12
            let corner = (side + 12) * 0.24
            ring.cornerRadius = CornerRadius(topLeft: corner, topRight: corner, bottomRight: corner, bottomLeft: corner)
            ring.borderThickness = Thickness(left: 2, top: 2, right: 2, bottom: 2)
            ring.padding = Thickness(left: 4, top: 4, right: 4, bottom: 4)
            if selected { ring.borderBrush = palette.accent } else { ring.borderBrush = UI.clear }
            if let bitmap = picture(id) {
                ring.child = UI.image(bitmap, size: side)
            } else if id == AppIconChoice.customID {
                let plus = UI.text("+", size: 24, color: palette.secondaryText)
                plus.horizontalAlignment = .center
                plus.verticalAlignment = .center
                ring.child = plus
            }
            tile.children.append(ring)
            let text = UI.text(name, size: 11, color: palette.text)
            text.horizontalAlignment = .center
            text.fontWeight = UWP.FontWeight(weight: selected ? 600 : 400)
            tile.children.append(text)
            try? AutomationProperties.setName(tile, label)
            tile.tapped.addHandler { _, _ in pick() }
            return tile
        }
        func tileRow() -> StackPanel {
            let row = StackPanel()
            row.orientation = .horizontal
            row.spacing = 8
            row.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset) - 6, top: 4, right: 14, bottom: 12)
            return row
        }
        func subheader(_ title: String) -> TextBlock {
            let t = UI.text(title, size: 11, color: palette.secondaryText, trimmed: false)
            t.fontWeight = UWP.FontWeight(weight: 600)
            t.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 12, right: 0, bottom: 2)
            SettingsIndexRecorder.section(title, element: t)
            return t
        }

        // The icon in use, large, with its name and what it is (the Mac's preview).
        let previewImage = Border()
        previewImage.width = 76
        previewImage.height = 76
        let previewName = UI.text("", size: 14, color: palette.text, trimmed: false)
        previewName.fontWeight = UWP.FontWeight(weight: 600)
        let previewDetail = UI.text("", size: 11, color: palette.secondaryText, trimmed: false)
        let current = UI.text(L10n.tr("CURRENT ICON"), size: 10, color: palette.accent, trimmed: false)
        current.fontWeight = UWP.FontWeight(weight: 600)
        let previewText = StackPanel()
        previewText.orientation = .vertical
        previewText.spacing = 2
        previewText.verticalAlignment = .center
        previewText.children.append(current)
        previewText.children.append(previewName)
        previewText.children.append(previewDetail)
        let preview = StackPanel()
        preview.orientation = .horizontal
        preview.spacing = 14
        preview.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 14, right: 14, bottom: 4)
        preview.children.append(previewImage)
        preview.children.append(previewText)

        let marks = tileRow()
        let backgrounds = tileRow()
        let readyMade = tileRow()
        readyMade.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset) - 6, top: 12, right: 14, bottom: 12)
        let own = tileRow()
        own.padding = Thickness(left: Double(DiaSettingsMetrics.cardRowInset) - 6, top: 12, right: 14, bottom: 6)

        let problem = UI.text("", size: 11, color: palette.secondaryText, trimmed: false)
        problem.textWrapping = .wrap
        problem.visibility = .collapsed
        var refresh: () -> Void = {}
        func select(_ id: String) {
            guard WindowIcon.selectedID != id else { return }
            WindowIcon.select(id)
            refresh()
        }
        func chooseImage() {
            guard let file = WinShell.pickFile(owner: owner(), title: "Choose an image for Cra’s icon") else { return }
            do {
                try WindowIcon.setCustom(from: file)
                problem.visibility = .collapsed
            } catch {
                problem.text = "“\(file.lastPathComponent)” isn’t an image Cra can read."
                problem.visibility = .visible
            }
            pictures[AppIconChoice.customID] = nil
            refresh()
        }
        let remove = UI.button(L10n.tr("Remove")) {
            WindowIcon.removeCustom()
            problem.visibility = .collapsed
            pictures[AppIconChoice.customID] = nil
            refresh()
        }
        let buttons = StackPanel()
        buttons.orientation = .horizontal
        buttons.spacing = 8
        buttons.verticalAlignment = .center
        buttons.children.append(remove)
        buttons.children.append(UI.button(L10n.tr("Choose Image…")) { chooseImage() })

        let sync = {
            let id = WindowIcon.selectedID
            let parts = AppIconComposition.parts(of: id)
            if let bitmap = picture(id) { previewImage.child = UI.image(bitmap, size: 76) } else { previewImage.child = nil }
            previewName.text = AppIconChoice.name(of: id) ?? AppIconChoice.name(of: AppIconChoice.defaultID) ?? ""
            if let parts, let mark = AppIconComposition.marks.first(where: { $0.id == parts.mark }),
               let background = AppIconComposition.backgrounds.first(where: { $0.id == parts.background }) {
                previewDetail.text = "\(mark.name) mark on \(background.name)"
            } else {
                previewDetail.text = id == AppIconChoice.customID ? "An image of your own" : "Ready-made"
            }
            marks.children.clear()
            for t in AppIconComposition.markTiles(current: id) {
                let mark = t.part.id
                marks.children.append(tile(name: t.part.name, label: "\(t.part.name) mark", id: t.id, selected: t.selected, side: 48) {
                    if let next = AppIconComposition.picking(mark: mark, from: WindowIcon.selectedID) { select(next) }
                })
            }
            backgrounds.children.clear()
            for t in AppIconComposition.backgroundTiles(current: id) {
                let background = t.part.id
                backgrounds.children.append(tile(name: t.part.name, label: "\(t.part.name) background", id: t.id, selected: t.selected, side: 48) {
                    if let next = AppIconComposition.picking(background: background, from: WindowIcon.selectedID) { select(next) }
                })
            }
            readyMade.children.clear()
            for option in AppIconChoice.readyMade {
                let pick = option.id
                readyMade.children.append(tile(name: option.name, label: "\(option.name) app icon", id: option.id, selected: id == option.id,
                                               side: 48) { select(pick) })
            }
            own.children.clear()
            own.children.append(tile(name: "Your own", label: "Your own app icon", id: AppIconChoice.customID,
                                     selected: id == AppIconChoice.customID, side: 48) {
                // Your own, before there is one: the picker, as the Mac's row does.
                if WindowIcon.hasCustom { select(AppIconChoice.customID) } else { chooseImage() }
            })
            own.children.append(buttons)
            remove.visibility = WindowIcon.hasCustom ? .visible : .collapsed
        }
        refresh = sync
        sync()
        syncs.append(sync)

        let composed = StackPanel()
        composed.orientation = .vertical
        composed.children.append(preview)
        composed.children.append(subheader("Icon"))
        composed.children.append(marks)
        composed.children.append(subheader("Background"))
        composed.children.append(backgrounds)

        let readyHeader = header("Ready-made", palette: palette)
        readyHeader.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        let ownHeader = header("Your own", palette: palette)
        ownHeader.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 20, right: 0, bottom: 8)
        let ownColumn = StackPanel()
        ownColumn.orientation = .vertical
        ownColumn.children.append(own)
        problem.margin = Thickness(left: Double(DiaSettingsMetrics.cardRowInset), top: 0, right: 14, bottom: 12)
        ownColumn.children.append(problem)

        let column = StackPanel()
        column.orientation = .vertical
        column.children.append(card([composed], palette: palette))
        column.children.append(readyHeader)
        column.children.append(card([readyMade], palette: palette))
        column.children.append(ownHeader)
        column.children.append(card([ownColumn], palette: palette))
        return column
    }
}
