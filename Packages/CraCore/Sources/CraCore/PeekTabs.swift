import Foundation

/// Where the tabs a Peek or a page's links make go (BrowserManager.openLinkTab and the Peek's
/// Add To Split on the Mac).
extension SidebarStore {
    /// A link a page opens in a new tab (target=_blank, Ctrl-click, a link leaving a Peek, #202):
    /// in the space of the tab it came from, right below that tab or its split when it is a Today
    /// tab (Arc), otherwise where new tabs go. With backgroundTabsBelowCurrent on, background
    /// tabs go after the earlier tabs it opened. A background tab is left unread.
    @discardableResult
    public func openLinkTab(_ url: String, from source: UUID?, inBackground background: Bool, window: UUID? = nil,
                            afterEarlierLinks: Bool? = nil, sourceSpace: UUID? = nil) -> SidebarItem {
        let space = sourceSpace ?? source.flatMap { spaceID(ofItem: $0) }
        let grouped = background && !isStandalone(window: window) && !isStandalone(space: space)
            ? source.flatMap { linkGroupSlot(for: $0) } : nil
        let slot = grouped ?? source.flatMap {
            linkTabSlot(below: $0, afterEarlierLinks: afterEarlierLinks ?? (background && settings.backgroundTabsBelowCurrent))
        }
        let tab = createTab(url: url, in: space, select: !background, parent: slot?.parent, index: slot?.index, window: window, referrer: source)
        if background, !isStandalone(window: window), !isStandalone(space: space), grouped == nil, let source {
            linkOpenedUngrouped(tab.id, from: source)
        }
        return tab
    }

    /// A split under `source` can take another pane (Arc's four, or Cra's eight with the setting on).
    public func canAddPane(to source: UUID) -> Bool {
        paneTabIDs(for: source).count < splitPaneLimit
    }

    /// Add To Split from a Peek (Arc's openInSplit), first half: the peeked page as a new tab in
    /// `source`'s space, and the tab it joins. Arc leaves a pinned tab or favorite where it is:
    /// outside a split its partner is a new Today tab at the top with a copy of its page. Nil when
    /// `source`'s split is full ("Cannot Add New Pane"). The app moves the live page into `tab`,
    /// then calls `joinSplit`.
    /// `container`: the Peek's tab container (#1716); the pinned tab's copy keeps the pinned tab's own.
    public func peekSplitTabs(url: String, title: String, beside source: UUID, window: UUID? = nil,
                              container: UUID? = nil) -> (tab: UUID, partner: UUID)? {
        guard item(source)?.isTab == true, canAddPane(to: source) else { return nil }
        let sid = spaceID(ofItem: source) ?? focusedSpaceID(window: window)
        var partner = source
        if isPinned(source), splitContaining(source) == nil, let page = item(source)?.tab {
            partner = createTab(url: page.url, title: page.savedTitle, in: sid, select: false, window: window,
                                container: page.containerID).id
        }
        let tab = createTab(url: url, title: title, in: sid, select: false, window: window, container: container)
        return (tab.id, partner)
    }

    /// Second half: `tab` joins `partner`'s split (or a new one at `partner`'s place) and its
    /// pane is selected.
    public func joinSplit(_ tab: UUID, with partner: UUID, window: UUID? = nil) {
        let split: SidebarItem?
        if let existing = splitContaining(partner) {
            addToSplit(existing.id, tabID: tab, at: nil)
            split = item(existing.id)
        } else {
            split = createSplit(with: [partner, tab], at: partner)
        }
        selectTab(split.flatMap { paneID(for: tab, in: $0) } ?? tab, window: window)
    }
}
