import CraCore
import Foundation
import WinUI

/// The menu is rebuilt for its page when it opens, not for the window's selection when a row is
/// picked. Handlers keep the page weakly, so an open menu can't keep a closed page or window alive.
@MainActor
final class ReloadMenuController {
    let menu = MenuFlyout()
    private let page: () -> WebPage?
    private let settings: () -> AppSettings?
    private let choose: (Bool, String) -> Void
    private let remembersMode: Bool
    private var kept: [AnyObject] = []

    init(page: @escaping () -> WebPage?, settings: @escaping () -> AppSettings?, remembersMode: Bool = false,
         choose: @escaping (Bool, String) -> Void) {
        self.page = page
        self.settings = settings
        self.remembersMode = remembersMode
        self.choose = choose
        menu.opening.addHandler { [weak self] _, _ in self?.build() }
    }

    private func build() {
        menu.items.clear()
        kept.removeAll()
        guard let page = page(), !page.isClosed, let settings = settings() else { return }
        let url = page.currentURL
        let developer = settings.isDeveloperMode(url: url)
        let context = ReloadMenuContext(target: ObjectIdentifier(page), url: url, developerMode: developer, remembersMode: remembersMode)
        let ignoresCache = settings.refreshesIgnoringCache(url: url)
        for (index, group) in ReloadMenuRows.shown(developerMode: developer).enumerated() {
            if index > 0 { menu.items.append(MenuFlyoutSeparator()) }
            for id in group {
                // Arc's words where they differ: Reload, Refresh (Ignore Cache) (#1733).
                let title = ReloadMenuRows.title(id) ?? WinKeyBindings.shared.action(id)?.name ?? id
                let action: @MainActor () -> Void = { [weak self, weak page] in
                    guard let self, let page,
                          let selection = context.selection(id, liveTarget: ObjectIdentifier(page), currentURL: page.currentURL, isClosed: page.isClosed),
                          let settings = self.settings() else { return }
                    if let choice = selection.cacheChoice { self.choose(choice, context.url) }
                    page.performReloadMenuAction(selection.action, settings: self.settings() ?? settings)
                }
                if let on = ReloadControl.checked(id, ignoresCache: remembersMode && ignoresCache) {
                    let item = ToggleMenuFlyoutItem()
                    item.text = title
                    item.isChecked = on
                    item.click.addHandler { _, _ in action() }
                    if let keys = WinKeyBindings.shared.action(id)?.primary?.windowsDisplay { item.keyboardAcceleratorTextOverride = keys }
                    kept.append(item)
                    menu.items.append(item)
                } else {
                    let item = UI.menuItem(title, action: id, action)
                    kept.append(item)
                    menu.items.append(item)
                }
            }
        }
    }
}
