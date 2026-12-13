# Windows PC test plan (cumulative)

All PC testing is batched into one session at the end of the implementation work. Each PR adds its steps here. Run them on the newest main build's CI artifact (`Cra-windows-x64`), in order. Tick each step and note what failed.

## Safety rules (every step)

- **Default browser:** never change it. Record the `HKCU\Software\Microsoft\Windows\Shell\Associations\UrlAssociations\http\UserChoice` and `https\UserChoice` ProgIds before and after (expected `AsideHTM` for both).
- **Launch at login:** don't change it. In onboarding, untick the default-browser option.
- **Before every key press or click,** check that the test Cra window is in front. Stop if it isn't.
- **Other browsers:** don't touch, quit or kill them or their data. Reading their files is fine.
- **Import** is read-only, with "Passwords and sign-ins" unticked. Never print or screenshot passwords or cookies. Report counts, never names of sites the user visited.
- **"Another app"** means Calculator, never Notepad.
- **The `cra` key:** export `HKCU\Software\Classes\cra` before the test and restore it with `reg import` after. Don't delete it.
- **Data folder:** use a throwaway `CRA_DATA_DIR`.
- **Cleanup:** delete the %TEMP% test folders and Cra crash dumps afterwards.
- **If the user is at the PC,** pause without input and wait.

## PR #44: import result card, sidebar rename (sync #17)

1. **Import result card.** Import from Another Browser ▸ Aside, with passwords unticked and no extensions ticked. The card stays up, says "Imported … from Aside", and closes on Done (and on Escape).
2. **Rename a tab.** Right-click a Today tab ▸ Rename…. The name becomes a field with its text selected. Type a name and press Return: the row shows it. Restart Cra: the name is kept.
3. **Escape and click-away.** Rename… again, type something, press Escape: the old name stays. Rename… again, type something, click the page: the typed name is kept.
4. **Double-click.** Double-click a tab row, a folder row and the space name in the header. Each turns into a field.
5. **Spaces and folders.**
   - Space menu ▸ Rename Space… renames the space; the header and the space dot's tooltip show the new name.
   - An empty or unchanged name keeps the old one.
   - Space menu ▸ New Folder: the new folder starts as a field. Folder menu ▸ Rename… works too.
6. **Command bar.** Ctrl+T, type "rename", run Rename Tab…: the open tab's row becomes a field. Also run "Duplicate Tab" and "Add to Favorites".
7. **Keys after a rename.** After Return or Escape, Ctrl+T opens the command bar without a click.

## PR #45: ad and tracker blocker, Privacy pane (sync #18)

1. **List loaded.** Start Cra with stdout redirected: within 10 s the log says "Cra: ad and tracker list: N domains" with N well above 10,000. `blocklist\domains.txt` and `NOTICE.txt` are in the build folder.
2. **Blocking on.** Open a news site with third-party ads (e.g. a big newspaper's front page). Ad slots stay empty or blank. Report counts only, never the sites' names beyond the test page.
3. **Site Control Center.** Open it from the sliders in the address pill: its Settings section shows Developer Mode and Block Ads & Trackers (On). Click Block Ads & Trackers: the row reads Off at once and the popover stays open. Reload: the ads load.
4. **Settings ▸ Privacy.** The sidebar lists Privacy between Tabs and Profiles. Its "Block ads and trackers" switch is off (it followed step 3). Turn it on, reload the page: ads are blocked again. The Site Control Center row reads On.
5. **Developer Mode from the Site Control Center.** Click Developer Mode: the striped bar shows over the page and the row reads On. Click again: it goes.
6. **First-party loads.** On a site whose own domain is on the list (a big ad company's own site), the page and its own images still load.
7. **Restart.** Quit and start Cra: the setting is kept, and blocking follows it.

## PR #46: Block cookie banners

1. **Off by default.** In a fresh `CRA_DATA_DIR`, Settings ▸ Privacy shows "Block cookie banners" off. A site with a OneTrust or Cookiebot banner shows it. Don't click Accept or Reject.
2. **On.** Turn it on and reload: the banner is gone and the page scrolls. A new tab on another site with a banner also shows none.
3. **Off again.** Turn it off and reload: the banner is back.
4. **Restart.** With it on, quit and start Cra: the switch is still on and banners stay hidden.

## PR #47: mouse back and forward buttons over the sidebar

Needs a mouse with side buttons (skip if the PC has none; agent-desktop may not send XBUTTONs, so ask the user to press them or skip).

1. **Over the sidebar.** With two spaces, press Back over a tab row: the previous space shows. Forward: the next one. Also over empty sidebar space and the space name.
2. **Over a page.** Back and Forward over the page go back and forward in the tab, not between spaces.

## PR #48: page menu's Open Link in New Tab

1. **Default (behind).** Right-click a link ▸ Open link in new tab: a new Today tab appears and the current page stays in front. The menu item keeps Chrome's wording.
2. **Switch setting.** Settings ▸ Tabs ▸ tick "Switch to links opened in new tabs from the page menu". Repeat: the new tab comes to the front. Untick it afterwards.
3. **Ctrl-clicks unchanged.** Ctrl-click a link: opens behind. Ctrl+Shift-click: opens in front. Same with the setting on.
4. **Rest of the menu.** Copy link address, Inspect and Back still work from the same menu.

## PR #49: split view menu items, Expand Current Split

1. **Add Split View.** Right-click the open Today tab ▸ Add Split View: an empty pane opens beside it with the command bar. Escape.
2. **Open in Split View.** Right-click another Today tab ▸ Open in Split View: it joins the open tab in a split, and its pane is selected. Repeat until four panes; a fifth says "Cannot Add New Pane".
3. **Expand Current Split.** Ctrl+T, type "expand", run Expand Current Split: the focused pane takes the window, the others go narrow. Drag a divider: the panes come back.

## PR #50: sidebar commands, Archive Tabs Below

1. **Collapse Pinned Tabs.** With 2+ pinned tabs, Ctrl+T ▸ "Collapse Pinned Tabs": only the open pinned tab (if any) stays listed. Run it again: all are back.
2. **Folders.** With a pinned folder holding a tab, run Collapse All Folders: folders close. Expand All Folders: they open.
3. **Reveal Tab in Sidebar.** Open a tab inside a folder, collapse the folder, run Reveal Tab in Sidebar: the folder opens. With the Library open, it closes too.
4. **Archive Tabs Below.** With 4 Today tabs, right-click the second ▸ Archive Tabs Below: the last two go to the archive (Library ▸ Archived Tabs lists them); the first two stay. The last tab's menu has no Archive Tabs Below.

## PR #51: mute a tab

Needs a page that plays sound; ask before opening a site, or use a local test page that plays a tone.

1. **Tab menu.** With sound playing in a Today tab, right-click it ▸ Mute: the sound stops and a crossed-out speaker shows between the favicon and the title. Its menu now says Unmute.
2. **Next page.** In the muted tab follow a link or load another page that plays sound: still quiet.
3. **Relaunch.** Quit Cra and start it again with the same data folder, open the tab: still quiet, speaker still there.
4. **Speaker click.** Click the speaker: the sound comes back and the speaker goes; the row isn't selected or renamed by the click.
5. **Command bar.** Ctrl+T, "mute", run Mute / Unmute Tab: the open tab mutes; run it again: it unmutes.

## PR #52: Copy URL without trackers, Copy URL as Quote, Stay On Top

1. **Copy URL.** Open `https://example.com/?utm_source=test&id=7&fbclid=x`, press Ctrl+Shift+C, paste into Cra's command bar: `https://example.com/?id=7`.
2. **Copy URL as Quote.** On example.com select "Example Domain", Ctrl+T, "quote", run Copy URL as Quote: the toast says "Copied URL as Quote" and the clipboard holds “Example Domain” then the address with `#:~:text=Example%20Domain`. With nothing selected, the toast says "Select Text to Copy as a Quote".
3. **Stay On Top.** Ctrl+T, run Stay On Top, then click Calculator: Cra stays in front of it. Run Stay On Top again and click Calculator: Calculator comes in front.

## PR #53: Move Tab to Space N

1. **Key.** With 2+ spaces, open a Today tab in space 1 and press Alt+Shift+2: the tab moves to space 2's Today and the window switches there with it open.
2. **Split.** In a split, press Alt+Shift+1: the whole split moves.
3. **Little Window.** In a Little Window (Ctrl+Alt+N, load a page) press Alt+Shift+1: the page opens as a tab in space 1.
4. **Incognito.** In an incognito window, Alt+Shift+1 does nothing.

## PR #54: Always use secure connections

1. **Switch.** Settings ▸ Privacy ▸ Connections ▸ Always use secure connections on. Open `http://http.badssl.com/` in a new tab: Chrome's "Connection is not secure" warning shows first.
2. **Private and other profile.** Same in a private window (Ctrl+Shift+N) and in a space on a named profile.
3. **Off.** Turn it off, reload: the page opens without the warning.
4. **Relaunch.** Turn it on, restart Cra: still on, and the warning still shows.

## PR #55: Clear Browsing Data

Use the throwaway CRA_DATA_DIR only: this deletes that profile's history.

1. **Key.** Visit example.com and example.org, then press Ctrl+Shift+Delete: a tab opens on Chrome's Delete browsing data dialog.
2. **Command bar follows.** In the dialog pick "Last hour" with "Browsing history" ticked and click Delete data. Ctrl+T, type "example": no history rows for the two pages.
3. **Settings.** Settings ▸ Privacy ▸ Data ▸ Clear… opens the same dialog in the browser window.
4. **Backspace.** Ctrl+Shift+Backspace does not open it.

## PR #56: Secure DNS

Only in the throwaway CRA_DATA_DIR (it writes that copy's Chromium Local State, not Windows' own DNS settings).

1. **Menu.** Settings ▸ Privacy ▸ Connections ▸ Secure DNS shows "Automatic" and the footnote about the network's own resolver. Open the menu: Automatic, Off, then Chrome's six providers, then Custom….
2. **Provider.** Pick Cloudflare (1.1.1.1): the button says so and the footnote names chrome.cloudflare-dns.com. Open `chrome://settings/security` in a tab: Chrome shows the same provider.
3. **Custom.** Pick Custom…: a field shows. Type `http://bad` and press Return: the red error asks for https:// templates. Type `https://dns.google/dns-query{?dns}`, click Use: the footnote names dns.google.
4. **Back.** Pick Automatic: the field goes and Chrome's page shows Automatic too.

## PR #57: Slow first response notice

Needs a local page that answers late. In PowerShell (no download), run this in its own window and leave it open; it answers each request after 30 s:

```powershell
$l = [System.Net.HttpListener]::new(); $l.Prefixes.Add('http://localhost:8765/'); $l.Start()
while ($l.IsListening) { $c = $l.GetContext(); Start-Sleep 30; $b = [Text.Encoding]::UTF8.GetBytes('<h1>Late</h1>'); $c.Response.OutputStream.Write($b, 0, $b.Length); $c.Response.Close() }
```

Close that window when done.

1. **Shows.** Ctrl+T, open `http://localhost:8765/`. Nothing for 10 s, then "Still waiting for localhost to respond" at the page's top right with Stop Loading and a ✕. It stays past 5 s.
2. **Goes on answer.** Wait: at 30 s the page shows "Late" and the toast goes.
3. **Stop Loading.** Reload, wait for the toast, click Stop Loading: the page stops and the toast goes.
4. **✕.** Reload, wait for the toast, click ✕: it goes and doesn't come back while that load waits; the page still answers at 30 s.
5. **Tabs.** Reload, switch to another tab before 10 s, wait 12 s, switch back: the toast shows at once. Switch away: it goes.
6. **Window move.** With the toast up, drag the window: the toast follows (stays at the page's top right).
7. **Little Window.** Ctrl+Alt+N, open the same address: the same toast after 10 s, Stop Loading works.

## PR #58: Zoom, Print and View Source keys

1. **Zoom.** On example.com press Ctrl+= twice: the page grows each time. Ctrl+- shrinks it, Ctrl+0 brings it back to 100 %. Open another example.com page: it keeps the zoom (Chromium keeps it per site).
2. **Split stays.** Ctrl+Shift+= still adds a split pane, without zooming.
3. **Print.** Ctrl+P opens Chrome's print preview. Press Escape (don't print).
4. **View Source.** Ctrl+U opens the page's source.
5. **Command bar and Settings.** Ctrl+T, type "zoom": Zoom In, Zoom Out and Zoom to Actual Size are listed with their keys; Settings ▸ Shortcuts lists them too.
6. **Little Window.** In a Little Window, Ctrl+= and Ctrl+0 zoom its page.

## PR #59: Launch settings (restore windows, start on a new tab)

In the throwaway CRA_DATA_DIR.

1. **Pane.** Settings ▸ Advanced shows "Opening and quitting" with "When opening Cra, restore windows from previous session" (on) and "Start on a new tab" (off).
2. **Restore off.** Open a second window (Ctrl+N), click into the first one, turn restore off, close Cra (close both windows), start it again: only the window used last comes back. Turn it back on, open a second window, restart: both come back.
3. **New tab on.** Turn "Start on a new tab" on, restart: the window opens with no tab selected and the command bar open for a new tab; every tab is still in the sidebar. Escape leaves the window empty; clicking a tab shows it.
4. **Link launch.** With it still on, close Cra and start it with a link: `Cra.exe https://example.com/` from the test folder. The window shows example.com and no command bar.
5. **Link later.** Restart (the bar opens), then run `Cra.exe https://example.org/` again while it's open: the bar closes and example.org shows.
6. **Off again.** Turn "Start on a new tab" off, restart: Cra opens on the tab used last.

## PR #60: Back to Pinned Page and Reset all tabs in this Space

1. **Menu.** Pin example.com, then follow its "More information..." link. Right-click the tab: "Back to Pinned Page" is at the end of the first group. Click it: the tab is back on example.com, named and iconed as before.
2. **Not shown at home.** Right-click it again on its pinned page: no "Back to Pinned Page".
3. **Command bar.** Navigate away again, Ctrl+T, type "pinned page", pick Reset Pinned Tab: back home.
4. **All in the space.** Pin a second site, navigate both pinned tabs away (one inside a folder), Ctrl+T, type "reset all", pick Reset all tabs in this Space: both go home; a Today tab is left as it is.

## PR #61: Sidebar and archive commands

1. **Clear Today key.** Open two Today tabs, press Ctrl+Shift+K: both are archived (Library ▸ Archived Tabs lists them).
2. **New Folder.** Ctrl+T, type "new folder", Return: a folder appears at the top of the pinned section with its name field open.
3. **New Space.** Ctrl+T, "new space": a new space appears in the dock. Delete it from its menu afterwards. In a private window it does nothing.
4. **Archive.** Ctrl+T, "view archive": the Library opens on Archived Tabs. Ctrl+T, "clear archive": the list empties (throwaway data folder only).

## PR #62: Website appearance (View ▸ Appearance)

1. With Windows in its usual app mode, open github.com in a tab. Command bar: "Switch to Dark Mode". The page turns dark without a reload. Open Settings: it is dark.
2. Command bar: "Switch to Light Mode". The page turns light. Close and reopen Settings: it is light.
3. Open a private window (Ctrl+Shift+N) with github.com, and a tab in a space on another profile: both follow Light and Dark too.
4. Command bar: "Switch to Automatic Appearance". Pages and Settings follow Windows' app mode again. Quit and restart Cra: the choice is kept (settings.json `websiteAppearance`).
5. Leave it on Automatic at the end.

## PR #63: Reveal Cra Data, Copy Cra Info, Language Settings

1. Command bar: "Reveal Cra Data". Explorer opens the throwaway CRA_DATA_DIR folder (sidebar.json, settings.json in it). Close that Explorer window.
2. Command bar: "Copy Cra Info". A "Copied Cra Info" toast shows. Read it with PowerShell `Get-Clipboard`: three lines, "Cra", "Chromium … · CEF 156…", and "Windows 11 25H2 (build 26200.…)".
3. Command bar: "Language Settings". A tab opens on Chromium's languages page in the current space. Close it.

## PR #64: Drag the window from the top of a page

1. Open example.com in a tab (not maximized). Press on the blank page area about 20 px below the page's top edge and drag 200 px right: the window moves with the pointer, and on release nothing in the page is selected.
2. Press on the "More information..." link if it is within the top band, or on the heading text: no window move (link/text pointer), the usual click or selection.
3. Double click in the top band: the window doesn't move.
4. Press near the top right corner (within 14 px of the edge, the scrollbar): no window move.
5. Settings ▸ Advanced: turn off "Allow window dragging from the top of webpages". Repeat step 1: the window stays. Turn it back on.

## PR #65: Export spaces and pinned tabs

1. Pin two tabs, put one in a folder, add a favorite. Settings ▸ General ▸ Your data ▸ "Export…". Windows' Save dialog opens in Downloads, suggesting "Cra Spaces <today>.html", type "Bookmarks file".
2. Save it to a %TEMP% test folder (not Downloads). Explorer opens with the file selected. Close Explorer.
3. Read the file with PowerShell: it starts with `<!DOCTYPE NETSCAPE-Bookmark-file-1>`, has a folder per space, "Favorites", the pinned tabs and the folder; no Today tabs. Count the `<A HREF` lines only (don't print URLs). Delete the file afterwards.
4. Open Export… again and Cancel: nothing is written.

## PR #66: Back and Forward history menu

1. In a new tab open example.com, then iana.org, then two more pages on iana.org by clicking links.
2. Right-click the sidebar's Back (←): a menu lists the three earlier pages, nearest first, by title. Pick the last row (example.com): the tab goes there.
3. Right-click Forward (→): the later pages, nearest first. Pick the last one: the tab goes there.
4. Open a fresh tab: right-clicking Back says "No Earlier Pages", Forward "No Later Pages".

## PR #67: Chromium follows Windows' display language

Don't change the PC's language settings.

1. In PowerShell, `(Get-WinUserLanguageList).LanguageTag` lists Windows' display languages. Note the first one Chromium has (en-US for "en" or "en-US", en-GB for other English regions).
2. Launch Cra; in a tab's DevTools console, `navigator.language` answers that language, and a page's right-click menu is in it.

## PR #68: pinned tab's favicon goes back home

1. Pin a tab on example.com and follow the link on the page (to iana.org). Click the tab's favicon in the sidebar: it goes back to example.com.
2. Follow the link again, then Ctrl-click the favicon: a new Today tab with the iana.org page appears at the top of Today, and the pinned tab is back on example.com and still selected.
3. Follow the link again, then double-click the favicon: it goes back once and no rename field opens.
4. Click the favicon of a pinned tab already on its page, and of a Today tab: each just selects the tab. A double-click on a tab's name still renames it.

## PR #72: Ctrl+Tab recent-tab switcher

1. In one space open five tabs and visit them in order A, B, C, D, E (E is open).
2. Hold Ctrl and press Tab once, keep Ctrl held: after about 0.15 s a panel of cards shows in the middle of the window, E first, D picked. Press Tab twice more: C, then B is picked. Let go of Ctrl: B opens.
3. A quick Ctrl+Tab (tap): the previous tab opens, no panel flashes.
4. Hold Ctrl, Tab, then press Escape, let go: the tab stays. Hold Ctrl, Tab, Left/Right arrows move the pick; Ctrl+Shift+Tab opens on the last card.
5. With the panel up, move the pointer over a card: it's picked; click it: that tab opens. With the panel up, click the page outside it: it closes without switching.
6. Ctrl+PgDn and Ctrl+PgUp move down and up the sidebar's tabs. Settings ▸ Shortcuts lists Next Recent Tab as Ctrl+Tab and Next Tab as Ctrl+PgDn.
7. A space with one tab: Ctrl+Tab shows its one card; a space with none shows nothing.

## PR #69: tab sleeping (Settings ▸ Tabs ▸ Memory)

Uses the throwaway data folder; this step takes about 17 minutes of waiting, so run other sections meanwhile in another window of the same Cra.

1. Settings ▸ Tabs: a "Memory:" group shows "Free memory from tabs I haven’t used in:" ticked with 4 hours, and a note naming the 10 tabs used last. Pick 15 minutes: the note drops the 10-tab sentence.
2. In one space open 12 tabs (example.com pages, e.g. example.com/?1 … ?12). In tab 2 open a page with a text field (e.g. duckduckgo.com) and type "cra test" without searching. In tab 3 play a muted-off video (a YouTube video with sound, low volume; ask the user first if sound is a problem).
3. Switch to tab 12 and leave tabs 1–11 hidden for 16+ minutes.
4. Open tab 1: it reloads (brief white flash / spinner). Tab 2 still has "cra test" typed. Tab 3's video kept playing (sound was heard throughout).
5. Set the setting back to 4 hours afterwards.

## PR #70: Manage Spaces (the Library's Spaces page)

Needs at least three spaces with a few pinned and Today tabs in each (use the throwaway data folder).

1. Right-click a space's icon in the sidebar's bottom bar: the menu has **Manage Spaces…**. Choose it: the Library opens on its **Spaces** page (rail: Downloads, Spaces, Archived Tabs). Each space has a card in its own colours, with its icon and name at the top, its pinned tabs, a divider, then its Today tabs. A + sits after the last card.
2. The sidebar widens to fit the cards. Resize the window narrower: the Library shrinks and leaves a thin slice of page, and the cards scroll sideways (scrollbar or Shift+wheel). Make the window wider again: the Library grows back.
3. Drag one card's four-way arrow (bottom left) to the right by about one card and let go: the card follows the pointer and lands one place right. The bottom bar's space order changes to match. Drag it back: the order is restored. A short drag (less than half a card) leaves the order as it was.
4. Open a card's ⋯ (bottom right), or right-click the card: Move Left is greyed out on the first card and Move Right on the last; on a middle card each one moves it one place.
5. Click a tab on another space's card: the Library closes, the window switches to that space, and the tab opens. Reopen the Library (Ctrl+Shift+L): it comes back on Spaces. Click a folder row on a card: the folder opens or closes.
6. Click the +: a new space's card appears at the end and the page stays open. Use ⋯ ▸ Delete Space on that card: the card goes away (no confirmation, as in the sidebar). ⋯ ▸ Clear Today empties that card's Today list. ⋯ ▸ Open Space switches to the space and closes the Library.
7. Escape on the Spaces page closes the Library; so does the rail's back arrow. Switch to Downloads and back: the search row hides only on Spaces.
8. The command bar (Ctrl+L or Ctrl+T, type "manage spaces") lists Manage Spaces…, which opens the page. In a private window (Ctrl+Shift+N) the command isn't listed and the Library rail has no Spaces button.

## PR #71: drag and drop in the sidebar

Needs a space with a folder, three or more pinned tabs, four or more Today tabs, two favorites, and a second space (throwaway data folder). Rows act on press, so a press selects the tab, then a drag starts once the mouse moves a few pixels.

1. **Reorder.** Drag a Today tab up over the top quarter of another Today tab: a ring and line show between the rows at the favicon's depth, the dragged row fades, a small card with its title follows the pointer. Let go: it lands there. A press and release without moving still just selects the tab.
2. **Pinned and Today.** Drag a Today tab above the divider (onto the pinned list): it becomes pinned. Drag a pinned tab below the divider: it moves to Today.
3. **Folders.** Drag a tab onto a closed folder's middle: the folder row gets an outline; let go: the tab goes in (open the folder to check) and the folder stays closed. With the folder open, drag over its row's bottom quarter: the line shows indented under it; let go: the tab is first inside. Dragging a folder starts without opening or closing it, and it can't be dropped into itself or its subfolder.
4. **Split.** Drag a tab over another tab's middle: an outline with a dashed half on the side of the pointer. Let go on the left half: a split with the dragged tab on the left, and it opens. Do the same on a pinned tab: a pinned split. Drag a third tab onto the split row's middle: it joins the split.
5. **Favorites.** Drag a Today tab between two favorite tiles: a vertical line shows the slot; let go: it becomes a favorite there. Drag a favorite tile to another slot: it moves. In a space with no favorites, dragging a tab shows an "Add to Favorites" card at the top; dropping on it adds the favorite.
6. **Another space.** Drag a tab onto the other space's icon in the bottom bar: the icon gets an outline, and after half a second that space comes forward. Let go on the icon: the tab moves to that space. Or keep going into the list and drop it between rows there.
7. **Space order.** Drag a space icon left or right along the bottom bar: a line shows where it lands; let go: the order changes (and stays after a restart).
8. **Scroll and cancel.** With a list longer than the window, drag a tab to the list's bottom edge: the list scrolls. Press Escape mid-drag: nothing moves and the marks go. Over the page (not yet a split target in this PR) letting go does nothing, and the page doesn't select text or react to the drag.
9. **Live folder.** Nothing can be dropped into a live folder (if one exists).

## PR #73: drag a tab onto the page to split it, drop links into the sidebar

Same setup as #71. For links you need a page with ordinary links, plus Calculator's window beside Cra for "another app" checks. Don't use Notepad.

1. **Lone page, sides.** With one page open, press a Today tab other than the open one and drag it onto the page near the right edge. A blue see-through region covers the right half. Near the bottom it moves to the bottom half. Let go on the right: a side-by-side split, the dragged tab on the right and open. Within about 40 DIPs of the sidebar nothing is offered.
2. **The pressed tab.** Press the open tab's row (or another tab, which the press opens) and drag onto the page: the page from before the press comes back while the drag offers a split, and the split is made with it. Drag back onto the sidebar or press Escape: the dragged tab shows again.
3. **In a split.** Over a two-pane split, a tab dragged near a pane's outer fifth offers a new pane there. Over a pane's middle, that whole pane is tinted, and letting go replaces it: the replaced tab goes back to the sidebar after the split. A split of four offers no new pane.
4. **Leaving.** Drag over the page and back to the sidebar: the tint goes, and the list's insertion line comes back.
5. **A link from a page.** Drag a link from a web page onto the sidebar's Today list. The insertion line shows between rows. Let go: a new tab with that address appears there, and the page you were on stays open. Over a tab's middle nothing is offered. Over a closed folder's middle, the folder is outlined and the link goes in first.
6. **Text and other apps.** Drag selected text that is an address (e.g. "https://example.com") from a page: it opens like a link. Plain words aren't taken. Drag an address from another app (e.g. Edge's address bar, if present): it opens too.

## PR #79: Restore Last Closed Tab (Ctrl+Shift+T) brings back pinned tabs

1. Pin a tab on example.com, open it, click a link so it's away from its pinned page (e.g. example.com → iana.org). Press Ctrl+W: the pinned tab unloads, goes back to example.com in the sidebar and the window shows the tab used before it.
2. Press Ctrl+Shift+T: the pinned tab opens again on the iana.org page it was on, still pinned (its slash shows it's away from home).
3. Archive a Today tab (Ctrl+W on it), then open a Peek and close it. Ctrl+Shift+T brings the Peek back; a second Ctrl+Shift+T brings back the archived tab.
4. A pinned split: make a split of two pinned tabs, move both away from home, Ctrl+W: both panes go home. Ctrl+Shift+T: the split comes back with both panes on their pages.
5. Settings ▸ Tabs ▸ General: tick "Reopen tabs from this Space only". Archive a tab in space A, switch to space B and archive one there, go back to A: Ctrl+Shift+T brings back A's tab and stays in A. Untick it afterwards.

## PR #80: Hide Sidebar (Ctrl+S) and the floating sidebar

Open a page with a long article. Use Calculator as the "other app".

1. **Hide.** Press Ctrl+S (or the sidebar button at the sidebar's top left): the sidebar goes and the page fills the window from its left edge. Ctrl+S again docks it.
2. **Reveal.** With the sidebar hidden, rest the pointer at the window's left edge (within about 5 DIPs) for a moment: the sidebar slides out over the page, rounded, 5 DIPs in from the edges. Brushing past the edge quickly brings nothing.
3. **Thrown past the edge.** With the window away from the screen's left edge, move the pointer quickly out of the window's left side and stop just beside it: the sidebar comes out.
4. **Using it.** Click a tab in the floating sidebar: it opens, and keys go to the page once the sidebar goes. Right-click a tab: the menu stays and the sidebar stays out while the menu is open. Rename a tab: the sidebar stays out while you type.
5. **Going.** Move the pointer right, past about 80 DIPs beyond the sidebar's edge: it slides away. Holding a mouse button (a text selection on the page) keeps it as it is.
6. **Docking a sidebar that is out.** While it is out, press Ctrl+S: it docks and the page moves right.
7. **Library.** With the sidebar hidden, press Ctrl+Shift+L: the sidebar comes out with the Library and stays out until the Library closes (Escape) and the pointer leaves.
8. **New windows and restarts.** With the sidebar hidden, Ctrl+N: the new window opens hidden too. Restart Cra: windows keep their hidden or docked sidebar. Dock it again afterwards.
9. **Empty window.** Hide the sidebar, then close every tab in the space (or switch to an empty space): the sidebar stays out over the empty window even with the pointer far away. Opening a tab lets it go.
10. **Other windows.** With Calculator in front of Cra, the pointer at Cra's left edge brings nothing out.
11. **Overlays.** With the floating sidebar out, open the Site Control Center from the sliders: it hangs under the sliders, not where the docked sidebar would be. Drag a tab from the floating sidebar onto the page: the split tint shows.

## PR #82: favorites grid, Tile Color, Share Favorites

1. **Columns.** With 1, 4, 5 and 9 favorites in a space: one favorite fills the row; four sit 4 across; five go 3 + 2; nine go 3 × 3. Tiles are about 47 DIPs tall with 8 DIP gaps.
2. **Tile Color.** Right-click a favorite ▸ Tile Color ▸ Blue: the tile turns blue, Blue is ticked. Open that favorite: the tile darkens slightly. Choose Default: back to the space's tile fill.
3. **Tone.** Give a favorite White in a dark space: its letter/icon draws dark. Black in a light space: it draws light.
4. **All favorites.** On a coloured favorite, Tile Color ▸ Use This Color for All Favorites: every favorite in the space takes the colour. Restart Cra: colours stay.
5. **Double-click home.** Open a favorite, follow a link, then double-click its tile: it goes back to its pinned page. A double-click on a favorite already on its page only opens it.
6. **Drop slot.** Drag a Today tab over the favorites with 5 favorites: the line lands between the tiles under the pointer, and the drop puts it there.
7. **Share Favorites.** Settings ▸ Tabs ▸ Share Favorites across Spaces on: two spaces on the same profile show the same favorites. Off: each space keeps its own copy.

## Sync #25: command bar suggestions follow the space's profile (#609)

1. With two spaces on different profiles, visit a distinctive page (e.g. example.org) in space A only, then archive it. In space B, type "example" in the command bar: neither the visit nor the archived tab is suggested. In space A both are.

## PR #86: Pause All Media

1. **Two windows.** Play a YouTube video in one tab and an audio page (any <audio>, e.g. an MP3 opened in a tab) in a tab of a second window (Ctrl+N). From the command bar (Ctrl+L, type "pause"), run Pause All Media: both stop, and the toast says "Paused 2 Tabs". Nothing starts playing again by itself.
2. **Nothing playing.** Run it again: "Nothing Is Playing".
3. **Little Window and Peek.** Play a video in a Little Window (Ctrl+Alt+N) and run Pause All Media from the Little Window's command bar: it pauses, and the toast shows in the Little Window.
4. **Sleeping tab.** A tab put to sleep (Settings ▸ Tabs ▸ Memory, short time) stays asleep after Pause All Media (its favicon stays dimmed, the page doesn't reload).
5. **Embedded player.** A page with an embedded YouTube iframe (another site) playing: Pause All Media pauses it (the toast may say "Nothing Is Playing": a known gap).

## PR #83: Save Page As, Use Selection to Find, Jump to Selection

1. **Save Page As.** On a normal page, press Ctrl+Shift+S: Windows' Save dialog opens in Downloads, named after the page's title with `.mhtml`, with types "Web Page, Single File" and "Web Page, HTML Only". Save: the toast says "Page Saved" and the .mhtml file opens in Cra or Edge showing the page with images.
2. **HTML Only.** Ctrl+Shift+S again, pick "Web Page, HTML Only" (the name turns to `.html`) and save: the file holds the page's markup, starting with `<!DOCTYPE html>`. Typing a name ending in `.html` while Single File is picked also saves HTML.
3. **Cancel.** Ctrl+Shift+S, then Cancel: nothing saved, no toast. A title with `/ : ? |` suggests a name with hyphens.
4. **Little Window.** In a Little Window (Ctrl+Alt+N, open a page), Ctrl+Shift+S saves its page the same way.
5. **Use Selection to Find.** Select a word on a page, open the command bar (Ctrl+L or Ctrl+T) and run "Use Selection to Find": the find bar opens holding the word, with a match count like 1/3. Run it again with the same word: it still searches. With nothing selected it does nothing.
6. **Jump to Selection.** Select text, scroll it off screen, then run "Jump to Selection" from the command bar: the page scrolls the selection to the middle.

## PR #84: Download location per profile

1. **Folder.** Settings ▸ Profiles: each row (Default too) has a button showing "Downloads ⌄". Open it, pick Other…, choose a folder such as `C:\Users\<you>\Desktop\CraTest` (make it first). The button shows "CraTest". Download a file (e.g. https://www.google.com/robots.txt, saved with Ctrl+S or any download link) in a space on that profile: it lands in CraTest.
2. **Other profile.** A space on a different profile still downloads into Downloads.
3. **Ask Where to Save Each File.** Pick it for the profile: the button shows "Ask Each Time", and the next download opens Windows' Save dialog in CraTest. Cancel: nothing is saved, the row says cancelled.
4. **Folder gone.** Pick the folder again, close Settings, rename CraTest: the next download goes to Downloads.
5. **Picking Downloads.** Other… → choose Downloads itself: the button goes back to "Downloads".
6. **Private window.** Ctrl+Shift+N follows Default's choice.
7. **Library.** Library ▸ Downloads ⋯ ▸ Open Downloads Folder opens the focused space's profile's folder. Afterwards set every profile back to Downloads and delete CraTest.

## PR #87: quit question, launch steps, app links, keep-active sites, installer

1. **Quit Cra?** Settings ▸ General ▸ Warn before quitting on. With one window and no Little Window, click the window's ✕: "Quit Cra?" shows over it. Cancel (and Escape) keeps Cra open; Alt+F4 twice while it shows asks only once. Quit closes Cra. Again, "Quit, and don't ask again": Cra closes, and next time the switch is off and nothing asks.
2. **Two windows.** With two windows, closing one asks nothing; closing the last asks.
3. **Downloads in progress.** Start a large download (e.g. a Linux ISO) and close the last window: "Downloads in progress" (Close Cra / Keep browsing), even with Warn before quitting off.
4. **Second launch (#299).** With Cra running, open a link from another app (or run Cra.exe again): the link opens in the running Cra and no profile or sign-in is lost; the running Cra keeps working.
5. **App links (#207).** On a page with `<a href="zoommtg://zoom.us/join?confno=1" target="_blank">` (or Ctrl-click a slack:// link): no new blank tab; Chrome's "Open …?" asks over the page (or nothing happens when no app is registered). A cra:// link with target=_blank does nothing.
6. **Keep sites active (#458).** Settings ▸ Tabs ▸ Memory ▸ Always Keep Sites Active…: add "example.com", pick "this address only", remove one; Escape closes; the count beside the button follows. With the timer at 15 minutes, a listed site's hidden tab is still loaded after 20 minutes while another site's tab sleeps.
7. **Installer.** From the CI artifact Cra-windows-x64-setup, run Cra-0.0.N-Setup.exe (no admin prompt): Cra installs to %LOCALAPPDATA%\Programs\Cra, is in the Start menu and opens. Run it again while Cra runs: Cra is closed and updated. Uninstall from Settings ▸ Apps: files and Start menu entry go, %LOCALAPPDATA%\Cra stays, and HKCU\Software\Classes\CraHTML is gone.

## PR #90: tab row close button, pinned slash, Edit Pinned Page

1. **Close on hover.** Hover a Today tab: an ✕ shows inside the row's pill near its right end, and the name shortens to leave room. Move away: the ✕ goes and the name runs longer. Click ✕: the tab is archived.
2. **Pinned minus.** Hover the open pinned tab: a minus shows (tooltip "Close and Keep Pinned (Ctrl+W)"). Click it: the tab unloads and stays pinned. A background pinned tab on its own page shows ✕ ("Archive this tab"): clicking it removes the pin.
3. **Unread dot.** Open a link in the background so a tab is unread: a small dot shows at the row's end, and hovering the row swaps it for the ✕.
4. **Slash.** Follow a link in a pinned tab: a slash appears after its icon. Back to Pinned Page: the slash goes.
5. **Edit Pinned Page.** Right-click a pinned tab ▸ Edit Pinned Page ▸ Edit…: a navy card centred on the window shows the saved URL selected. Type "hello world": Save is disabled. Type example.com and press Return: the tab loads example.com if it was on its pinned page. Escape cancels. Replace Pinned URL with Current is enabled only when the tab is away from its page, and makes the current page its home (the slash goes).
6. **Favorites.** The same Edit Pinned Page submenu is on a favorite tile's menu.

## PR #81 (continued): command bar notice, shortcut priority, Essential Shortcuts, search settings, split and Peek

Use Calculator as the "other app". Settings ▸ Profiles ▸ Search must have "Include search engine suggestions" on for steps 1–3.

1. **Notice badge.** Ctrl+T: a round (i) shows at the right end of the empty field. Type `you`: when "Search YouTube  Tab" shows, the (i) goes.
2. **Banner.** Ctrl+T, click the (i): a black banner "We talk to your search engine…" takes the last row's place (four rows instead of five), with Search Settings… and Dismiss in the space's colour. Click "here": the bar closes and crabrowser.app/privacy opens in a new tab.
3. **Search Settings… and Dismiss.** Open the banner again, Search Settings…: Settings opens on Profiles, with Search engine and the suggestions switch. Back in Cra, open the banner, Dismiss: the (i) and banner go and don't come back on later Ctrl+T, even after a restart.
4. **Search engine.** Settings ▸ Profiles ▸ Search engine: pick DuckDuckGo, Ctrl+T, type `cats`, Return: DuckDuckGo searches. Put Google back.
5. **Per space.** Right-click a space's header ▸ Search Engine: Default (Google) is ticked; pick Bing. In that space Ctrl+T `dogs` Return searches Bing; another space still searches Google. Set it back to Default.
6. **Site colour.** Settings ▸ Advanced ▸ Command bar ▸ "Fill the command bar with the site’s color" on. Ctrl+T, `youtube`, Tab: the bar turns dark red; Escape leaves it. Turn the switch off.
7. **This space's tabs.** Advanced ▸ "Only this space’s tabs" on: Ctrl+T finds open tabs in the current space only. Turn it off.
8. **Bar look.** Ctrl+T: the field is taller (64), rows 46 tall 4 apart; the selected row and the scope pill (Tab on `youtube`, then a site without a colour) take the space's focus colour; the pill is fully round.
9. **Menu shortcuts.** Right-click a tab: Close Tab shows Ctrl+W at the right, Duplicate and the others show their keys where Windows has one. Change Close Tab's key in Settings ▸ Shortcuts, right-click again: the new key shows. Reset it.
10. **Essential Keyboard Shortcuts.** Ctrl+T, `essential`, Return: a dark card at the screen's top right with five rows and blue key caps (Ctrl T, Ctrl Tab…). View All opens Settings ▸ Shortcuts. Open it again, Escape or ✕ closes it.
11. **Task Manager / Cast.** On a page, Ctrl+T `task manager` Return: Chrome's Task Manager opens. `cast` opens Chrome's Cast dialog (or says "Nothing to Cast").
12. **Shortcut priority.** Settings ▸ Shortcuts ▸ Find in Page: the priority pop-up shows Prefer Websites with its line. On a page whose own Ctrl+F does nothing (example.com), Ctrl+F still opens Cra's find bar. On a Google Doc, Ctrl+F opens the doc's own find. Set Close Tab to Use Both: on a page that keeps Ctrl+W (none common; on example.com Ctrl+W closes the tab right away since the page hands it back). Set it back to Prefer Cra.
13. **Little Window.** Ctrl+Alt+N, Ctrl+T, click (i) (if not dismissed): "here" opens the privacy page in the browser window.
14. **Switcher split card.** Make a split of two tabs (tab menu ▸ Add Split View), switch to another tab, Ctrl+Tab and hold Ctrl: the split shows as one card, a dark frame with two pane pictures as wide as the panes and each pane's favicon under it, no title. Let go on it: the split comes back.
15. **Switch to Split View 1–4.** Settings ▸ Shortcuts ▸ Switch to Split View 2: give it a key (Ctrl+Alt+Shift+2 won't do on layouts where it types; try Ctrl+Shift+8 for it). In a split of three, the key focuses the second pane. Remove the key.
16. **Link menu.** Right-click a link on a page in a browser window: under "Open link in new window", Open Link in Split View then Open Link in Little Window. Split View opens it in a pane beside the tab; Little Window opens one in front. In a private window only Split View shows; in a Little Window or Peek only Little Window. Chrome's own "Open link in split view" doesn't show.
17. **Peek on a call.** In a Peek, open https://webcammictest.com and allow the camera. Click the Peek's Close: it widens into a red pill with a hang-up glyph and "Confirm"; it goes round again after 10 s. Click Close twice: the Peek closes. Ctrl+W twice closes too; one click outside keeps the pill. Without a camera, Close closes at once.

## PR #91: loading bar

1. **Slow page.** Load a slow page (for example https://httpbin.org/delay/3): a small pill pulses at the top middle of the page while it waits, widens into a track once the server answers, a bright segment sweeps it while the page loads, then it flashes and shrinks away.
2. **Fast reload.** Ctrl+R on a quick page: the sweep and the flash show briefly with no flicker or leftover bar.
3. **Ink.** On a white page the bar is dark; on a dark page (or with the developer bar showing, Ctrl+Shift+D) it is white.
4. **Clicks.** While it shows, clicking or dragging the page right under the bar works as if it weren't there (the page-top window drag still works).
5. **Tab switch.** Switch tabs while one loads: the bar follows the tab in front, with no flash on switching. Minimise the window while loading: no bar is left on screen.
6. **Placement.** With a split view, a hidden sidebar and a resized or moved window, the bar stays centred over the page area at the top.

## PR #93: icon picker, theme editor, Delete Space…, + menu

1. **Icon picker.** Right-click the space name ▸ Change Space Icon…: the picker opens with Emoji selected and the current emoji's row at the top, highlighted. Type "rocket": 🚀 shows; click it: the header and dock show it. Icon tab: pick a glyph; the dock shows it. Trash: the space has no icon (a dot in the dock). Right-click a dock icon of another space ▸ Change Space Icon…: the picker points at that icon.
2. **Theme editor.** Space menu ▸ Edit Theme Color…: the card opens to the right of the sidebar, over the page (not hidden behind it). Drag on the pad: the sidebar colour follows live. + adds a second knob (gradient); − removes. Light / Dark change the card and the sidebar. Swatch arrows page through 5 pages. Intensity and Grain sliders change the sidebar. Click away: the editor closes; restart Cra: the theme stayed.
3. **Edit Space… command.** Ctrl+L, type "edit space": it opens the same editor.
4. **Delete Space….** Space menu ▸ Delete Space…: Windows asks "Delete your “X” Space?" Cancel keeps it; OK deletes it and its tabs go to the archive. Command bar "delete space" with one space left: only a notice, nothing deleted. Library ▸ Spaces card ⋯ ▸ Delete Space… asks too.
5. **+ menu.** Click + in the dock: a menu with New Space, New Folder, New Split, New Tab and their keys. New Split is greyed out with no tab open. Each row works.

## PR #103: Create a Space page

1. **Opens.** Ctrl+Shift+N or Ctrl+L, "New Space", or + ▸ New Space: the sidebar's favorites, header and tabs give way to "Create a Space": a card picture, the title and subtitle, the name field with a faint +, Profile (Default) and Choose a Theme, then Create Space (greyed) and Cancel. The page shows no tab, the sidebar takes a new theme, and the dock has a lit dot after the last space. The name field has the keys.
2. **Name and icon.** Type a name: Create Space lights up; delete it: greyed again. Click the + in the field: the icon picker; pick an emoji: it shows in the field.
3. **Profile.** Click the Profile row: Default and each profile, the current one ticked; pick one and the pill shows it. Hover the (i): the profiles note.
4. **Theme.** Choose a Theme: the theme editor opens beside the sidebar; the sidebar follows each change and the dock's dot becomes the picked icon.
5. **Create.** Create Space (or Return in the name field): the new space opens with the name, icon, theme and profile; the old space has its own theme back. Restart Cra: both stay.
6. **Cancel.** Open the page again; Cancel, Escape, or clicking another space in the dock: the page goes, no space is made, the old space's theme comes back.
7. **Library.** Library ▸ Spaces ▸ +: still makes a space at once (no page).
8. **Search Engine row.** Pick an engine on the page, create the space, Ctrl+L and search: it goes to that engine.
9. **Move to ▸ New Space….** Right-click a tab ▸ Move to ▸ New Space…: the page opens; Create Space: the tab is in the new space.

## PR #94: download row menu (Pause, Resume, Cancel)

1. **Running.** Start a big download (e.g. a Linux ISO). Hover the Library button so the list shows, right-click its row: Pause Download and Cancel Download (Show in Folder once the .crdownload exists). Pause: the row says Paused and bytes stop. Right-click again: Resume Download, and it carries on.
2. **Cancel.** Cancel Download: the row says cancelled; its menu only has Hide from Cra.
3. **Finished.** On a finished .zip, the menu reads Open Zip Archive, Copy Zip Archive, Show in Folder, then Hide from Cra and Move to Recycle Bin. Copy, then paste in an Explorer window: the file is copied there. A .txt says "Open txt".
4. **Move to Recycle Bin.** The file leaves the folder for the Recycle Bin (restore it from there) and the row disappears. Hide from Cra removes only the row.
5. **Library.** Library ▸ Downloads rows have the same menu for finished files.

## PR #95: Arc's dialog sheet before quitting

1. **Downloads in progress.** Start a big download, then close the only Cra window (its X or Ctrl+Shift+W): a navy card over the window's middle reads "Downloads in progress" with Keep browsing (ESC badge) and Close Cra (blue, ↩ badge). Escape or Keep browsing: Cra stays, the download goes on. Close again and press Return (or click Close Cra): Cra quits.
2. **Two windows.** With a second window (or a Little Window) open, closing one doesn't ask. A second Alt+F4 while the card is up doesn't stack another card.
3. **Warn before quitting.** Settings ▸ General ▸ Warn before quitting on (the only such switch; Advanced has none), no downloads: closing the last window asks "Quit Cra?" with "Quit, and don’t ask again" at the card's left. Cancel keeps Cra; "Quit, and don’t ask again" quits and the switch is off at the next launch.
4. **Look.** Buttons darken (blue) or lighten (Cancel) under the pointer; the card's corners are rounded and it has Windows' shadow. Alt+F4 on the card closes only the card.

## PR #97: folders keep the open tab in sight, Change Icon, Icon Color, Move to

1. **Open tab in sight.** Open a tab inside a folder, then close the folder: the open tab stays listed under it, and the closed folder's glyph shows three dots. Click the folder: it opens with all its tabs.
2. **Glyph.** Folder rows show a folder icon, open or closed, instead of ▸/▾.
3. **Change Icon.** Right-click a folder ▸ Change Icon…: a picker hangs under the row with "Icon" and 24 symbols. Pick the star: it shows on the folder's glyph. Open the picker again: the star is highlighted and a bin (Remove Icon) shows; click it to clear the icon.
4. **Icon Color.** Right-click ▸ Icon Color ▸ White, then Black, then Auto: the glyph's colour follows, and the choice is ticked.
5. **Move to.** Right-click a folder with tabs ▸ Move to ▸ another space: the folder and its tabs go to the end of that space's Pinned, and the window stays on the current space. Move to ▸ New Space…: a new space is made and the folder moves into it.
6. **Menu order.** Collapse/Expand, Change Icon…, Rename…, New Folder Inside, Icon Color, Move to, then Delete Folder (archives tabs).
7. **Restart.** Restart Cra: the icons and colours stay.

## PR #99: Picture in Picture, imported extensions stay removed

1. **Picture in Picture.** Play a YouTube video, open the command bar (Ctrl+T or Ctrl+L) and run Picture in Picture: the video floats in Windows' own PiP window. Run it again: the video goes back into the page. On a tab with no video, nothing happens and no error appears.
2. **On leaving a video tab.** Turn on Settings ▸ Advanced ▸ Media ▸ "Enable Picture in Picture when you leave a video tab". Play a video, then switch to another tab: the video floats. Switch back: it returns to the page. With the switch off, switching tabs leaves the video in the page. A paused video doesn't float.
3. **Little Arc.** In a Little Arc window playing a video, the command bar's Picture in Picture floats it too.
4. **Imported extension removal.** Import an extension (Import from Another Browser) or Add Unpacked Extension…, restart Cra, then open chrome://extensions and Remove it. Within about 10 seconds the folder under %LOCALAPPDATA%\Cra\Extensions\<id> is gone. Restart Cra: the extension doesn't come back, in any profile. An extension installed from the Web Store and removed also stays gone.

## PR #101: jump pill back to the open tab

1. **Showing.** In a space with enough Today tabs to scroll, open a tab near the top and scroll the list down until its row is wholly out of sight: a dark pill with that tab's favicon and an up arrow appears 7 DIPs below the list's top, centred. Scroll back until any part of the row shows: the pill goes. Do the same with a tab near the bottom: the pill sits at the bottom with a down arrow.
2. **Click.** Click the pill: the list scrolls (animated) so the open tab's row is in the middle, or as near as the list allows, and the pill goes. Hovering the pill lightens it slightly.
3. **Split.** Open a split view and scroll its row away: the pill shows both panes' favicons, overlapping.
4. **No pill.** With the open tab in sight, on a favorite, or with nothing open, no pill shows. Resize the window shorter: the pill appears if the row leaves the view.

## PR #102: download badge on the footer's download glyph

1. **Ring.** Start a big download: a small round badge appears on the bottom right corner of the sidebar footer's download glyph, with a ring that fills as the download goes and a down arrow in it. The "45%" text beside the glyph is gone while the badge shows. Light and dark spaces: the disc is white or dark grey and the ring stays readable.
2. **Two at once.** Start a second download: the ring shows both together (it drops back, then fills).
3. **Done.** Let them finish: the ring goes, a check shows for about a second, then the badge goes.
4. **Cancelled.** Start one and cancel it from its row menu: the badge goes with no check.
5. **Stuck.** A download that receives nothing for 30 s: the badge goes and the text (0 bytes) shows instead.

## PR #106: download flight onto the downloads button

1. **Flight.** With the sidebar out and Cra in front, click a download link: a navy disc with a light ring, a down arrow and a soft blue glow jumps from the pointer, rises a little, then falls onto the download glyph in the sidebar's footer, shrinking as it lands (about a second). Its arrow turns from pointing down-right to straight down.
2. **Clicks go through.** Click the page while it flies: the click reaches the page.
3. **No flight.** With the sidebar hidden (Ctrl+S), or when the download starts while another app is in front, nothing flies; the download still shows in the list.
4. **Scaling.** At 150 % display scaling the glyph is the same size relative to the window and lands on the glyph.

## PR #107: Delete Space… on Arc's dialog card

1. Space menu ▸ Delete Space… (and Library ▸ Spaces card ⋯ ▸ Delete Space…): Arc's navy card over the middle of the window, "Delete your “X” Space?", the archive line, a red Delete with ↩ and Cancel with ESC. Escape or Cancel keeps the space; Return or Delete deletes it and its tabs go to the archive. The keys go back to the page after.
2. With one space left: the card says "You need at least one space." with only OK; nothing is deleted.

## PR #108: the "+" past the last space (touchpad)

1. On the last space, swipe two fingers on the touchpad as if going to the next space: a round disc with a + comes in from the sidebar's right edge, its ring filling as you keep pulling. Pull back: it goes back out.
2. Pull until the ring is full (the disc turns solid), hold a moment, lift: Create a Space opens. Lift as soon as it turns full, or before: nothing happens.
3. On any other space the same swipe still goes to the next space. Shift + mouse wheel on the last space does nothing (no disc). An incognito window shows no disc.

## PR #116: each tab keeps its own favicon

1. **Same host, different icons.** Open two tabs on one host whose pages have different icons (for example two AWS console services, or two local dev servers on localhost with different ports). Each row shows its own icon, not the last one loaded.
2. **Relaunch.** Restart Cra without opening those tabs: each row still shows its own icon straight away.
3. **New tab borrows the site's.** Type a new address on one of those hosts in the command bar: the suggestion shows that site's last icon.
4. **Incognito.** In an incognito window, icons show but nothing new is written to %LOCALAPPDATA%\Cra\Favicons for those tabs.

## PR #109: keep Cra in the notification area

1. **Setting.** Settings ▸ Advanced ▸ Opening and quitting ▸ "Keep Cra in the notification area" on: Cra's icon appears by the clock (it may sit in the overflow ^ at first). Off: the icon goes.
2. **Closing the last window.** With it on (and Warn before quitting on too), close the only window: nothing asks, the window closes, Cra.exe keeps running (Task Manager) and the icon stays. Click the icon: the same window comes back with its tabs. Close it again and press Ctrl+Alt+N: a Little Window opens at once.
3. **Menu.** Right-click the icon: New Window (Ctrl+N), New Incognito Window, New Little Window, Settings… (Ctrl+,), Quit Cra. Each opens what it says; New Window with no window open brings back the closed one rather than a blank second session.
4. **Quit Cra.** With a download running, the icon's Quit Cra asks "Downloads in progress" over a window; Close Cra quits (the icon goes, Cra.exe ends). Start Cra again: every window comes back.
5. **Start again while hidden.** With no window open, start Cra from the Start menu: the window comes back (no second Cra).
6. **Turning it off with no window.** Hard to reach (Settings opens a window), so only: with the setting on and the window closed, open Settings from the icon, turn it off: the icon goes and Cra stays open.
7. **Explorer restart.** Restart Windows Explorer from Task Manager: the icon comes back.

## PR #111: website languages for each profile in Settings ▸ Profiles

1. **Rows.** Settings ▸ Profiles: each profile's row has a "Website languages: …" line, such as "English (United States), English". A profile never opened says "Chromium’s default languages".
2. **Languages….** Click Languages… on Default: Chromium's language settings open in a tab of a space on Default, and the window comes to the front. Add a language there, reopen Settings ▸ Profiles: the line lists it.
3. **Another profile.** For a profile whose space isn't the one shown, Languages… opens the page in that profile's space (the window switches to it).
4. **No space.** A profile no space uses: Languages… is greyed out with the tip "Set this Profile on a Space first."

## PR #114: Settings ▸ Advanced ▸ About

1. **Card.** Settings ▸ Advanced, at the bottom: an About card with "Cra 0.x.y" (a CI build's version; just "Cra" for a local build), the engine line ("Chromium … · CEF …") and the data folder (%LOCALAPPDATA%\Cra).
2. **Copy.** Click the version: it reads "Cra version copied to clipboard" for 2 s, then goes back. Paste into Notepad: "Cra 0.x.y · Chromium … · CEF …".
3. **Copy Cra Info.** The command bar's Copy Cra Info now starts with "Cra 0.x.y" on a CI build.

## PR #118: Settings ▸ Links

1. Open Settings (Ctrl+,). The sidebar lists General, Tabs, Links, Privacy, Profiles, Extensions, Shortcuts, Advanced, in that order, and Links has the link glyph.
2. Click Links. It shows Little Window (blurb, "Open Little Window when I press Ctrl+Alt+N in any app", "Links from other apps open in Little Window"), Peek (blurb, Shift held, links to other sites with "Note: This only affects Favorites and Pinned tabs", "in every tab" greyed out until the one above is on), Air Traffic Control ("Choose where links open inside Cra.", the button and the route count) and New tabs ("Switch to links opened in new tabs").
3. Toggle each switch, close Settings and reopen it: each keeps its state. Turn "links to other sites" on and the every-tab switch becomes clickable.
4. Click Air Traffic Control…: the routes sheet opens from the button as before. Add a route and the count beside the button goes up.
5. Tabs no longer has a Links group; its General, Spaces, Address bar, Sidebar, Favorites, Tab Cleanup and Memory groups are unchanged, and Always Keep Sites Active… still opens its sheet.
6. Back and forward in the Settings toolbar move between Tabs and Links.

## PR #119: import from Firefox and Zen

Needs Firefox (and, if possible, Zen) installed with a few bookmarks and open tabs. Quit them first, or leave them open to check the running-session path.
1. Open Import from Another Browser… (command bar or Settings ▸ General). Firefox is listed with "Bookmarks and open tabs"; Zen, if installed, with "Spaces, Essentials and pinned tabs". A PC without them doesn't list them.
2. Pick Firefox. A 🦊 Firefox space appears: the toolbar's bookmarks pinned at the top, then "Bookmarks Menu" and "Other Bookmarks" folders (when they hold any), and Firefox's open tabs in Today. The card says what came over.
3. With Firefox still running, import again: its open tabs come from the running session, and nothing crashes or hangs while Firefox holds places.sqlite.
4. Zen: pick it. Each Zen space comes over with its name, emoji and colour; Essentials are the favorites in every space; pinned tabs sit in their folders; a Bookmarks folder holds Zen's bookmarks. Note Zen's data folder if it isn't %APPDATA%\zen (then Zen isn't listed).
5. The "Passwords and sign-ins" box doesn't break a Firefox import: it brings no passwords and says nothing went wrong.
6. The extensions page doesn't appear for Firefox or Zen.

## PR #120: added block lists (Settings ▸ Privacy)

1. Settings ▸ Privacy ▸ Content blocking has a "Block lists" row under "Block ads and trackers", with Add List….
2. Add List… ▸ type `https://raw.githubusercontent.com/StevenBlack/hosts/master/alternates/gambling-only/hosts` ▸ Add (or press Enter). The row shows the list's name, then "Fetching…", then "N domains · Updated now". The log (chromium.log or the console) says "block lists: N domains, 1 added list".
3. Visit a domain from that list (one that isn't in Cra's own list): it's blocked with ads and trackers on. Turn ads and trackers off: it loads, and the Block lists rows dim and Add List… is greyed out.
4. Add List… ▸ type `not a url` ▸ Add: it says to enter the list's web address and stays open. Type an address that 404s: the row says "The server answered 404. Cra tries again later." with Try Again.
5. Choose File… picks a local hosts file; it appears with the file's name.
6. Quit and reopen Cra: the lists are still there with their counts, without fetching again (Updated keeps its time). %LOCALAPPDATA%\Cra\Blocklists holds one .txt per list.
7. Remove a list: its row goes, its file goes, and its domains load again.

## PR #121: onboarding's privacy step and address bar layout

Run with a fresh data folder (`CRA_DATA_DIR` pointing at an empty folder) so the onboarding shows.
1. After the cover (and the default browser step, if shown), "Privacy in Cra, you’re in control" shows with "Block third-party ads and trackers" ticked and its caption. Back returns to the previous step.
2. Untick it and Continue: Settings ▸ Privacy's "Block ads and trackers" is off afterwards. Tick it again from Back: it's on.
3. Make it yours: under the colours, "Choose where the address bar goes:" with Sidebar and Toolbar; Sidebar is ringed on a fresh install. Pick Toolbar: it's ringed, focus stays on it, and once the onboarding ends the toolbar shows above the page (Settings ▸ Tabs ▸ Address bar matches).
4. Keyboard: Tab reaches both tiles; Space or Enter picks one; Enter on the card still presses Continue.

## PR #122: Arc's sheet with a field and Don't ask again

1. Settings ▸ Profiles ▸ Rename… on Default and on another profile: Arc's navy sheet over the Settings window, "Rename your Profile", the name selected in the field. Clear the field: Save dims and Return does nothing. Type a name and press Return: the row shows it. Escape and Cancel leave the name.
2. Settings ▸ Profiles ▸ Delete… on a profile no space uses: "Delete “…”?" with a red Delete Profile. Cancel keeps it; Delete Profile removes the row.
3. In a Little Window, pick another profile on its chip: the sheet "Open this page in …?" with a "Don’t ask again" box (not Windows' message box). Change Profile reloads the page in that profile. Tick Don't ask again and change again: the next change doesn't ask (HKCU\Software\Cra has shouldBypassConfirmLittleWindowProfileDialog = 1; delete the value to undo).
4. The quit prompt and Delete Space… still look and behave as before.

## PR #123: Rebuild profiles from Arc

Needs Arc for Windows with a space on a profile other than Default, and the same-named space on Default in Cra (put it on Default with Set Profile first).

1. Settings ▸ Profiles shows Rebuild from Arc… beside Create Profile (hidden without Arc). Click it: "Move this space to its Arc profile?" lists "<space> → <Arc profile>". Cancel changes nothing.
2. Move Spaces: the space is on that profile (Settings ▸ Profiles row, the space menu) and a sheet says "1 space moved" with how many passwords and sign-ins come in. Quit and reopen Cra: the space is signed in to the sites it is in Arc.
3. Run it again: "No spaces to move".
4. The command bar's "Rebuild Profiles from Arc…" does the same over the browser window.

## PR #124: App icon picker

1. Settings ▸ General ▸ App icon shows four tiles (Segments, Midnight, Mono, Violet) with pictures; Segments is ringed on a fresh install.
2. Pick Violet: the ring moves, and at once the browser window's title bar, its taskbar button, Alt+Tab and the Settings window show Violet. Open a new window and a Little Window: they show Violet too.
3. Quit and reopen Cra: still Violet (HKCU\Software\Cra appIcon = violet). Pick Segments: Cra.exe's icon comes back everywhere.
4. Icons look crisp at 100 % and 150 % display scaling (no black edges).

## PR #129: Picture in Picture toggles

1. Play a video, run Picture in Picture from the command bar: it floats. Run it again: the video goes back into the page (PR #99's step 1 failed here before). Run it a third time: it floats again. Same in a Little Window.

## PR #131: download fixes from the 22 Nov PC test

1. Start a big download, open Library ▸ Downloads (Ctrl+J): it's listed under Today with its progress line, and its right-click menu has Pause and Cancel. It moves to a finished row when done.
2. Cancel a running download from its menu: the row keeps its file name and says Cancelled.
3. On a page with several download links (e.g. a release page), click one, then another and a third: each one downloads; no prompt, nothing silently dropped.
4. Without Arc installed, the command bar's Rebuild Profiles from Arc… says "Arc isn't installed".

## Sync #31: Previous/Next Space reach the Library, Arc's icon set

1. On the first space, press Ctrl+Alt+Left. The Library opens (the page last shown).
2. Press Ctrl+Alt+Right. The Library closes, back on the first space.
3. On the last space, press Ctrl+Alt+Right. It wraps to the first space.
4. Hide the sidebar (Ctrl+S) with the pointer away from the edge. On the first space, Ctrl+Alt+Left wraps to the last space (no Library).
5. Settings ▸ General ▸ App icon lists Segments, Original, Candy, Hologram, Neon, Fluted Glass, Schoolbook, Colorful, Canary, Early Birds, Midnight, Mono and Violet, each with its picture. Picking Neon changes the window and taskbar icon; pick Segments again after.

## PR #137: Back closes a link's tab

1. Open a page with a link that opens a new tab (a target=_blank link). The new tab opens.
2. In the new tab, click Back (header ← or Alt+Left). Expect: the tab closes and the tab it came from is selected again; the closed tab is gone from Today.
3. In a new tab, follow one link, then Back twice. Expect: the first Back goes to the previous page, the second closes back to the source tab.
4. Type an address in a fresh tab. Expect: Back is greyed out and does nothing.
5. Open a Little Window from a link, press Alt+Left with nothing behind. Expect: the Little Window closes. A Peek with nothing behind stays open.

## PR #140: Pin extensions to the toolbar

1. Turn on the toolbar (Settings ▸ Tabs ▸ Address bar, or Toggle Toolbar). Have at least one extension with a popup (uBlock Origin Lite).
2. Open the Site Control Center (sliders). Hover an extension tile. Expect: a small round pin badge at its bottom-right corner; tooltip "Pin".
3. Click the badge. Expect: the badge stays, filled; the extension's icon appears in the toolbar just left of the sliders; the tile moves to the front of the grid.
4. Click the toolbar's extension button. Expect: its popup opens (hanging from the sliders).
5. Open a second window. Expect: the same pin there. Quit and relaunch Cra. Expect: the pin is still there (%LOCALAPPDATA%\Cra\pinned-extensions.json exists).
6. Switch to a space on another profile. Expect: that profile's own pins (none at first).
7. Back in the first profile, hover the badge (tooltip "Unpin") and click. Expect: the toolbar button goes.
8. Turn the extension off in chrome://extensions while pinned. Expect: its toolbar button goes; turning it back on brings it back.

## PR #141: Pins in the sidebar's address pill

1. Toolbar off (the default). Pin one extension from the Site Control Center. Expect: its icon appears in the sidebar's address pill just left of the sliders; clicking it opens its popup.
2. Pin three more (four in all) with the sidebar at its usual width. Expect: once they would squeeze the address under about 120 DIPs, none show in the pill (they're still in the toolbar when it's on).
3. Drag the sidebar wider. Expect: the pins come back in the pill once they fit.
4. Turn the toolbar on. Expect: the pins move to the toolbar (the pill steps aside as before).

## PR #142: A pin's popup hangs from it

1. With an extension pinned and the toolbar on, click its toolbar button. Expect: the popup opens right under that button, its right edge at the button's.
2. Toolbar off: click the pin in the sidebar's address pill. Expect: the popup opens under that pin.
3. Open the same extension from its Site Control Center tile. Expect: the popup hangs from the sliders, as before.

## PR #144: An import brings the extension pins

1. In Chrome (or Edge), pin an extension to the toolbar. Quit that browser.
2. In a fresh Cra data folder (CRA_DATA_DIR), run Import from Another Browser… from that browser, ticking that extension.
3. Restart Cra when it asks. Expect: the extension is pinned in Cra (toolbar or sidebar address pill), and %LOCALAPPDATA%\Cra\pinned-extensions.json (or the CRA_DATA_DIR one) lists it.
4. In a Cra that already has its own pins, import again. Expect: Cra's pins stay as they were.

## PR #153: permission cards wait for their tab, downloads list hover, onboarding extensions

1. Open https://webcammictest.com (or any page that asks for the camera) in one tab and reload it, then switch to another tab before the card shows. No card shows over the other tab. Switch back: the camera card shows now.
2. With the camera card up, switch to another tab: the card goes. Switch back: it shows again. Answer Allow: the page gets the camera.
3. Two tabs each asking (e.g. a camera page and a location page): only one card at a time; answering the first brings the second when its tab is in front.
4. Hover the footer's download button until the downloads list opens, then move the pointer slowly straight up from the button into the list: it stays open the whole way and a row can be clicked.
5. Fresh onboarding (`CRA_DATA_DIR` pointing at an empty folder, as for PR #121): at "Bring your stuff over" pick Chrome (with extensions Cra doesn't have). An "Extensions from Chrome" list shows, the ones on in Chrome ticked, with Back and Import. Back returns to the browsers; Import brings the picked extensions (they load after a restart) and the result names them.

## PR #148: Native messaging hosts (1Password and others)

1. Have the 1Password desktop app (or Bitwarden) installed, with its browser integration on for Chrome or Edge. Install its extension in Cra.
2. Launch Cra. Expect: regedit shows HKEY_CURRENT_USER\Software\Chromium\NativeMessagingHosts\com.1password.1password (or com.bitwarden.desktop) with the same default value as under Software\Google\Chrome\NativeMessagingHosts; %LOCALAPPDATA%\Cra\native-messaging-hosts.json lists it; chromium.log has no "Can't find manifest for native messaging host".
3. In the extension, unlock with the desktop app. Expect: it connects to the app (this is the check that stock CEF reads that key).
4. If you have ChatGPT's desktop app: expect no com.openai.codexextension entry under Cra's key.

## PR #151: Back and forward across a relaunch

1. In a tab, go a.com → follow links to two more pages (three in all). Quit Cra and relaunch.
2. Select that tab. Expect: ← is on; Back goes to the second page, Back again to the first; then → goes forward through them.
3. Back once, then follow a different link. Expect: Forward is now off (the saved pages ahead are gone); Back returns as expected.
4. Close the tab and reopen it (Ctrl+Shift+T). Expect: Back still goes to its earlier pages.
5. A tab opened from a link in another tab, after a relaunch with saved pages: Back steps through the saved pages first, and only then closes back to the tab it came from.
6. In a private window: nothing is saved (no file in %LOCALAPPDATA%\Cra\PageList for its tabs).

## PR #152: Spare pages

1. Open a new tab (Ctrl+T) and load any site; wait two seconds; open another new tab and load a site. Expect: it loads normally, and Back is off on it (no blank page behind it).
2. Right-click Back on that tab. Expect: "No Earlier Pages".
3. Switch to a space on another profile and open a tab there. Expect: it loads signed in as that profile (the spare came from the right profile).
4. Open a second window, open a tab there. Expect: normal. Close the first window. Expect: no crash; new tabs keep working.
5. In a private window, open tabs. Expect: normal (no spares there).

## PR #159: your own app icon

1. Settings ▸ General ▸ App icon: five tiles, the last "Your own" with a +. Click it: Windows' file picker opens. Pick a photo (JPEG): the tile shows it in a rounded square, it's ringed, and the title bar, taskbar button and Alt+Tab show it at once.
2. Choose Image… again with a PNG logo on a transparent background: the logo fills the icon without a tile behind it.
3. Pick a text file: "… isn't an image Cra can read." shows under the buttons and the icon stays.
4. Pick Midnight, then Your own again: each switches at once. Quit and start Cra: Your own is still shown.
5. Remove: the tile goes back to +, Remove hides, and Segments is picked and shown.

## PR #160: the speaker on a tab that plays sound

1. Play a YouTube video in a tab. Expect: within about a second, a speaker shows between the tab's favicon and title in the sidebar.
2. Pause it. Expect: the speaker goes about 2 s later. Play again: it comes back.
3. Click the speaker while it plays. Expect: the tab mutes (crossed-out speaker, no sound). Click again: sound and the playing speaker return.
4. Play audio in a background tab, then Clear on Today. Expect: the playing tab stays; the quiet ones are archived.
5. Leave a few tabs open for a minute while nothing plays. Expect: no speakers, no lag or CPU spike.

## PR #163: the now-playing player in the sidebar

1. Play a YouTube video, then switch to another tab. Expect: a card at the bottom of the sidebar with the video's favicon, dimmed previous/next, and pause.
2. Click pause on the card. Expect: the video pauses and the glyph turns to play. Click play: it plays again.
3. Hover the card. Expect: the title row shows the video's title, a Picture in Picture button and ✕. Click the title or favicon: Cra goes back to the tab and the card hides while it's on screen.
4. Play audio in two background tabs, then hover. Expect: two cards, the older on top. Move away: only the newest stays.
5. Click ✕ on a card. Expect: that tab pauses and its card goes.
6. In a background tab, play a short notification sound (under 5 s). Expect: no card.
7. Pause a card's tab, then go to another site in that tab. Expect: its card goes. Close a playing tab: its card goes.
8. With a card showing, scroll the tab list to the bottom. Expect: the last tab can be scrolled out from under the card.

## PR #165: a tab that only downloaded closes

1. Ctrl+T and type a big file's download address (e.g. https://proof.ovh.net/files/100Mb.dat): the file downloads (badge and list), and the new tab closes, back on the tab before it. No blank tab is left; Ctrl+T and other keys work.
2. Ctrl+T again and type a second download address on the same site (https://proof.ovh.net/files/10Mb.dat): it downloads too, and its tab closes the same way.
3. While the first is still running, its progress keeps moving in the downloads list and it finishes as Done.
4. Type a download address over a page that's showing (Ctrl+L in a tab with a site): the file downloads and the page stays as it was.

## PR #168: music notes on a playing favorite

1. Make open.spotify.com or soundcloud.com a favorite and play a track. Expect: within a second, small ♪ and ♫ notes rise from the top of the tile's icon and fade over about 2 s, drifting over the tiles next to it.
2. Pause. Expect: no new notes; the ones in the air finish rising and fade.
3. Mute the tab while it plays. Expect: the notes keep rising (as in Arc).
4. Play a normal youtube.com video in a favorite. Expect: no notes (only music sites).
5. Switch to a light space theme. Expect: dark grey notes on light tiles, white notes on dark ones.

### PR #169: Zen's favicons on import
- With Zen installed and its tabs having loaded at least once: Import from Another Browser… ▸ Zen. The favorites (Essentials) and pinned tabs show their sites' icons right away, before any page is opened.
- A site Zen only had an SVG icon for falls back to Cra's usual icon (no crash, no blank square).

## PR #170: translate a page (Google Translate's website)

1. Open https://www.lemonde.fr. Expect: "Translation Available" under the sidebar's address (with the toolbar on: a translate button before the sliders).
2. Click it. Expect: a popover saying "Translate this page to English?" (or your Windows language) with Options and Translate.
3. Translate. Expect: the page reloads as www-lemonde-fr.translate.goog in English and a toast says "Translated to English". Click a link: it stays translated.
4. Open the popover again. Expect: "Translated from French." and Show Original. Click it: back on lemonde.fr, toast "Translated back to French".
5. Options ▸ Choose Another Language ▸ German. Expect: the page shows in German.
6. Options ▸ Never Translate This Site. Expect: the button goes, and it stays gone after a reload and a restart.
7. Open an English page (bbc.co.uk). Expect: no translate button.

## Carried over from earlier PRs

- **#43, Ctrl+T at launch:** import a space, restart, and press Ctrl+T without clicking (passed 3 of 3 on 2026-11-14; recheck once).
- **#42, extensions:** AdBlock's welcome tab doesn't come back on later launches (passed 2026-11-13; recheck once).
- **Known gap:** Default apps still doesn't list Cra (PR #29).
- **Cosmetic:** the focus ring on Settings' Back button is clipped.
- **Open bug:** unstyled pages show black text on dark grey (#1F1F1F).

## PR #92: Arc hover tips
1. Rest the pointer on the toolbar or sidebar buttons: after about 1.6 s a capsule in the space's colours appears off the button's bottom-right corner. "Copy URL" shows Ctrl/Shift/C key caps.
2. Move straight to the next button: its tip shows at once. Click: the tip goes, and the next tip waits the full delay again.
3. Sidebar tabs and the Library rows: the tip follows the pointer. Space icons: the tip sits centred above.
4. Little Window: the tip is Little Arc's navy. Near the right or bottom screen edge the tip stays on screen. Settings still shows WinUI tips.

## PR #104: drag the sidebar's edge
1. The pointer turns into ↔ over the sidebar's right edge, 4 DIPs either side of it. A new install opens 328 DIPs wide (it used to be 280).
2. Drag the edge: it follows the pointer between 164 and 500. Drag slowly past 228 and it holds there for about 14 DIPs; a quick drag goes past without holding.
3. Drag under 82 and the sidebar hides at once. Drag back without letting go and it comes back at 164. Let go while it's hidden and Ctrl+S brings it back at the width the drag started from.
4. Let go and quit, then reopen: the width is kept. A second window takes the new width too.
5. With the Library open, a Peek open or the sidebar hidden there's no ↔ at the edge. Nothing stays on screen after the window is minimized or moved.

## PR #105: sidebar on the right
1. Settings ▸ Tabs ▸ Sidebar: tick "Sidebar on the right". Every open window moves its sidebar to the right edge at once, with the page on the left. Untick it and they go back.
2. On the right, the edge drag works the other way: dragging left makes the sidebar wider. Snapping and hiding under 82 still work.
3. Hide the sidebar (Ctrl+S): it comes out from the right edge when you push the pointer there, and goes when you move away.
4. A Peek's card centres over the page part, and the veil leaves the sidebar on the right alone. The loading bar sits over the middle of the page.
5. Quit and reopen: the side is kept.

## PR #110: active and inactive sidebar look
1. Make a one-colour space (New Space ▸ pick one colour, or a space whose theme is solid). With Cra in front, the sidebar shows the colour over a grey, a little darker than the plain colour in dark mode.
2. Click another app (Notepad): the sidebar goes to a lighter, flat greyed version of the colour. Click back into Cra: it returns at once.
3. Open the command bar (Ctrl+T) or Settings dialog: the sidebar keeps its active look while they are in front.
4. Minimize and restore: inactive while minimized, active once back.
5. Settings ▸ Personalization ▸ Colors ▸ turn Transparency effects off, then switch spaces: the sidebar shows one grey under the colour, the same whether Cra is in front or not. Turn it back on.
6. A gradient preset space (Ink, Moss…) looks as before and does not change when Cra loses the front.

## PR #112: optional toolbar
1. Settings ▸ Tabs ▸ Address bar: tick "Show the address in a toolbar above the page". Every window shows a 32 px bar over the page; the sidebar loses its ← → ↻ and address pill (the sidebar button stays).
2. The bar shows ← →, ↻, the site's host in the middle, then the sliders and Split View on the right. On a coloured site (github.com dark) the bar takes the page's colour after a load; a new site starts white.
3. Load a slow page: ↻ turns into ✕; clicking it stops the load. ← and → are dim when there's no history.
4. Click the host: the command bar opens on the URL. Right-click it: Copy URL, Show Full URL (the path appears dimmed after the host), Hide Toolbar.
5. The sliders open the Site Control Center hanging under them.
6. Hide the sidebar (Ctrl+S): a sidebar button appears at the left end of the toolbar (at the right end with the sidebar on the right).
7. A site in Developer Mode shows the developer bar instead; a split shows no toolbar and the sidebar's controls come back.
8. Command bar ▸ Toggle Toolbar turns it off and on.

## PR #115: sidebar colours shared with the Mac (themes)

1. A gradient preset space (Ink, Moss, Brand): the sidebar shows both colours, top to bottom, not one flat colour. The page area between split panes matches the sidebar's top.
2. A light preset (Parchment, or the yellow-green one): tab titles are a very dark shade of the theme colour (not plain black), the open tab is a near-white pill, and favorite tiles are a faint darker tint.
3. Edit Theme Color… → pick two colours on the pad: the sidebar shows the gradient a little see-through (over grey), and goes paler and flatter when another app is in front (as #110 does for one colour).
4. Make a space Auto with a different dark half (pad on Auto, then pick a colour on Dark): with Windows in dark app mode the sidebar shows the dark half; View ▸ Appearance ▸ Light (command bar) switches it to the light half at once.
5. The Library, Downloads tray and Spaces page take the same colours as the sidebar.

## PR #113: narrow sidebar header
1. Drag the sidebar narrower than about 212 px: the sidebar button disappears from the header, ↻ is replaced by •••, and ← → ••• sit tight together at the right.
2. Click •••: a menu with Reload (Ctrl+R) and Toggle Sidebar (Ctrl+S); both work.
3. Widen the sidebar again: the sidebar button and ← → ↻ come back, spaced apart.
4. With the toolbar on (PR #112), the header shows only the sidebar button at any width.

## PR #117: the Spaces menu from the space dock

1. Right-click the dock at the bottom of the sidebar beside the space icons (not on an icon): a menu opens with New Space, Edit Space, Change Profile, Delete Space, then Next and Previous Space, then every space by name with its emoji or symbol and the open one checked, Ctrl/Alt keys on the first nine, then Manage Spaces….
2. Pick another space: the sidebar switches to it. Pick Next Space: it moves one on.
3. Rename a space to a 30-character name: its row ends in "…" after 24 characters, and hovering it shows the whole name.
4. Right-clicking a space icon still shows that space's own menu (Rename Space…, Change Space Icon…).

## PR #132 (all-spaces switcher, search shortcuts by keys)
1. Settings ▸ Shortcuts: type "ctrl t" in the search. Only New Tab shows. "Ctrl+Shift+T" shows only Reopen Closed Tab. "ctrl shift" shows nothing.
2. Settings ▸ Shortcuts: bind "Next Recent Tab in All Spaces" to Ctrl+` (or any chord with Ctrl). Open tabs in two spaces. Hold Ctrl and press the chord: the switcher lists tabs from both spaces, each with its space's name in a pill at the top left of the picture. Press again to move, then let go of Ctrl: Cra goes to that tab and its space.
3. A quick tap of the same chord switches to the previous tab without showing the panel. Ctrl+Tab still lists only the current space, with no pills.

## PR #134: folder hover previews with search
1. Put 3+ tabs in a pinned folder (one inside a nested folder) and close the folder. Rest the pointer on the folder row without moving: about half a second later a dark card opens just right of the sidebar, centred on the folder. It lists every tab, nested ones included, the one used last at the top, each with its favicon and "N minutes ago" / "Just now". The search field has a blinking caret and reads "Search <folder name>…".
2. Move the pointer off the folder and not onto the card: the card goes at once. Move from the folder onto the card: it stays. Hover a row: it lights up.
3. Type part of a title or address: rows filter; type nonsense: "No tabs matching that search 🤔". Move the pointer away while text is typed: the card stays open. Escape closes it.
4. Open the card, press ↓ ↓ then Enter: that tab opens and the card goes. Click a row: same.
5. Right-click a row: Copy Link (paste it in the address bar), Open in Split View (it joins the open tab), Duplicate (a copy opens), Archive (the row leaves; archiving the last one closes the card).
6. Click the folder while the card is up: the folder opens and the card goes. An open folder or an empty folder shows no card. Click the page while the card is up: it goes.
7. Settings ▸ Sidebar on the right (or right-hand sidebar): the card opens left of the sidebar. A folder near the window's bottom: the card stays ~18 px inside the window.
8. Settings ▸ General ▸ Show Previews: untick Folders; resting on a folder shows nothing. Tick it again.

## PR #135: automatically hide the toolbar
1. With the toolbar on, tick Settings ▸ Tabs ▸ Address bar ▸ "Hide the toolbar until the pointer reaches the top of the page" (or right-click the toolbar's address ▸ Automatically Hide Toolbar). The toolbar goes and the page fills the window's height.
2. Move the pointer to the very top of the page and rest a moment: the toolbar slides over the page's top (the page doesn't move). Move down into the page: it goes about a third of a second later.
3. Passing quickly over the top edge doesn't bring it out.
4. Open the Site Control Center from its sliders: the toolbar stays while the card is open.
5. A Developer Mode site or a split shows its bar as usual, not hidden.

## PR #136: space gradient at 45° in Oklab (#669)
1. Give a space a two-colour theme with clearly different colours (e.g. red and teal) in the theme editor. The sidebar's colour now changes from its top left corner toward the bottom right: the top right of the sidebar is already a little toward the second colour, the bottom left further, the bottom right furthest. Lines of one colour run at 45°, not flat across.
2. Resize the window much wider, then much taller: the gradient's direction stays 45° and the sidebar's bottom gets closer to (wide) or past (tall) the last colour.
3. Settings ▸ Tabs ▸ sidebar on the right: the sidebar starts part way along the gradient (more of the second colour), with no seam or jump after switching sides.
4. Hide the sidebar (Ctrl+S) and bring it out from the edge: the floating sidebar shows the gradient with no flicker.
5. A one-colour theme still reads as one flat colour. Library ▸ Spaces cards run their gradient diagonally.

## PR #138: Paste and Go from the command bar (#610)
1. Copy `https://example.com` in another app (Notepad). Ctrl+T, type "paste and go" and pick Paste and Go: a new tab opens on example.com.
2. Copy some words (e.g. "best pizza in town", over two lines): Paste and Go opens a new tab searching them on one line in the default search engine.
3. With an Air Traffic Control route for a site to another space, copy that site's link: Paste and Go opens it in that space and switches there.
4. Empty the clipboard (copy an image, or restart): Paste and Go beeps and opens nothing.
5. Text with accents or emoji (e.g. "café ☕") searches exactly that text.

## PR #139: Arc's tips on the space dock
1. Rest the pointer on a space icon in the dock at the bottom of the sidebar without moving: about half a second later (sooner than a toolbar button's tip) a capsule appears centred above the icon, in the space's colours, not the old Windows tooltip.
2. It reads the space's name, then a pill with a small smiling face and the profile's name ("Default" for no profile), then key caps (Alt, 1) for the first nine spaces. A tenth space shows no caps.
3. Move to the next icon while the tip shows: its tip comes at once. Click an icon: the tip goes.
4. Rename a profile in Settings ▸ Profiles: the pill shows the new name next time.
5. Near the window's left or right screen edge the tip stays on screen.

## PR #143: faded unlit dock icons
1. Give three spaces colourful emoji (e.g. 🍎 🌊 🌻) and one a picture icon. In a space that isn't any of them, the dock shows those icons faint and almost grey (a hint of colour left), not just see-through.
2. Hover one: it comes back in full colour while the pointer is on it. Click it: that space opens and its icon stays in colour; the one you left fades.
3. The emoji are the same size and position as before (centred in the cell, no clipping), on a light and a dark theme.
4. Symbol icons (Icon tab) still show faint in the text colour.

## PR #149: favorite tile hover and the open tile's rim
1. Hover a favorite tile that isn't open: it turns a shade darker on a light theme, lighter on a dark one. The open tile doesn't change under the pointer.
2. The open favorite has a thin grey rim (white-ish on dark themes). On a light theme its fill is a soft white, not near-white.
3. A favorite with a Tile Color: hovering shades it; open, it has the rim too.
4. Settings ▸ Tabs ▸ Colorful favorite outline on: the open favorite's rim takes its logo's colours (Gmail: red/blue/yellow/green), running corner to corner. A plain black/white logo (GitHub, X) gets a single ink rim. Off again: the grey rim returns.

## PR #145 (Alt-click split)
1. In a normal tab, Alt-click a link (for example on news.ycombinator.com). The link opens as a split pane beside the page, and nothing appears in Downloads.
2. Ctrl+Alt-click another link: it opens as a pane too. With the split full, Cra shows "Cannot Add New Pane".
3. Alt-click a link in a Little Window or a Peek: Chromium's normal behaviour stays (a download).
4. A file link that is a real download (a .zip) clicked without Alt still downloads.

## PR #147: the toolbar address's menu
1. Show the toolbar (command bar ▸ Toggle Toolbar) and right-click its address. The menu reads Copy URL (Ctrl+Shift+C), Capture… (Ctrl+Shift+2), Capture Full Page, a line, Manage Extensions…, a line, Show Full URL, Automatically Hide Toolbar, Hide Toolbar.
2. Capture… copies the visible page (toast "Screenshot Copied to Clipboard"); Capture Full Page copies the whole page top to bottom.
3. Manage Extensions… opens the extensions page in a new tab.
4. Ctrl+T, type "capture full page": the command is listed and works the same.

## PR #146: space switch slide
1. With three spaces in different colours, click the third space's dock icon from the first: the favorites, space header and tab list slide in from the right in about a fifth of a second, settling without bouncing, while the sidebar's colour blends from the first space's to the third's. The dock at the bottom doesn't move.
2. Click back to the first: it comes in from the left. Alt+2 / Ctrl+Alt+Left/Right and Shift+wheel over the sidebar slide the same way.
3. Switch twice quickly: the second slide starts from where the colours are, with no flash of the old space.
4. Settings ▸ Accessibility ▸ Visual effects ▸ Animation effects off: switches are instant again. Turn it back on.
5. Clicking tabs, renaming, dragging rows during or right after a slide works normally (no row stuck shifted sideways).

## PR #150 (rename a split, Ctrl+J toggles the Library)
1. Right-click a split's sidebar row: the menu has Rename…, Duplicate and Move to ▸ (Reset Name and Icon only after a rename).
2. Rename… → type "Research", Enter: the row shows "Research". Reset Name and Icon brings back "Left | Right".
3. With a pane focused, run Rename Tab from the command bar: the split's row takes the field.
4. Duplicate makes a second split; Move to ▸ another space moves the split there.
5. Ctrl+J opens the Library on Downloads; Ctrl+J again closes it. With the Library on Archive, Ctrl+J switches to Downloads instead of closing.

## PR #154 (a bar on each split pane)
1. Make a split of two pages with View ▸ Show Toolbar off: each pane has a 32 DIP bar over its page, and the page starts under it.
2. The focused pane's bar has ← → ↻, the address, the sliders, Split View Options and ✕. The other pane's bar shows ← →, the address and ✕; with the pointer over it, the rest appears without the bar shifting.
3. Click ← on the unfocused pane: it takes the focus and goes back. Click its address: the command bar edits that pane's address.
4. Split View Options: Separate Tab from Split, Flip, Copy Link and Close this Split Pane each act on that pane. ✕ closes that pane.
5. Back to one pane: the bars go and the page fills the area again (with Show Toolbar on, the window's toolbar comes back).

## PR #155: Blank Window (#220)
1. Ctrl+T, type "blank window" and pick Blank Window. A new window opens with the command bar up. Its sidebar reads "This Window" at the top with a grey "Move to…" at the right, then only its tabs: no favorites, no pinned section or line, no space icons and no + at the bottom. The sidebar is Arc's grey-violet (dark) or lavender-white (light).
2. Open two tabs in it. Right-clicking a tab shows no Add to Favorites or Pin. Clicking "This Window" does nothing.
3. In the Blank Window, Alt+1, Ctrl+Alt+Right (next space) and the command bar's Edit Space, Delete Space and Manage Spaces do nothing. A typed address that Air Traffic Control routes to another space still opens in the Blank Window.
4. Click "Move to…": it lists your spaces (no "This Window"). Pick one: the Blank Window closes, its two tabs are at the top of that space's Today, and the one it had open shows in the main window without reloading (a half-filled form or a scrolled page stays as it was).
5. Open another Blank Window with a tab and close it: reopening Cra doesn't bring its space back as a space. Leave one open and quit Cra: next launch reopens it with its tabs.
6. With a Blank Window and a normal window open, click a link in another app: it opens in the normal window, not the Blank one.
7. Tear-off (#219): drag a Today tab from the sidebar out past the window's edge onto the desktop (no Cra window under the pointer) and let go. A Blank Window the size of the first one opens centred on the pointer with just that tab, its page not reloaded (a video keeps playing, a signed-in site stays signed in). Near a screen edge it stays a little inside. On a second monitor it opens on that monitor.
8. Letting go over another Cra window, or dragging an incognito tab, a folder or a split out, opens nothing new.
9. Hold Back or Forward (#416): visit three pages in one tab, then press and hold the sidebar's ← for about a second without moving: the list of earlier pages opens under it, and picking one goes there. A quick click still just goes back one page. Do the same with the toolbar's Back and Forward (Settings ▸ show the toolbar). Holding ← on a tab with no history opens nothing.

### PR #156: Library ▸ Media
1. Ctrl+Shift+L opens the Library; Media is the rail's first page. Before opt-in it shows Arc's card ("Your Media in the Library", gradient Show Media button, lock + privacy line).
2. Press Show Media: within a second or two, tiles appear two per row, newest first, from Documents, Desktop, Downloads and Pictures\Screenshots (take a Win+Print Screen first). Thumbnails fill in; videos have a white ▶.
3. ⋯ menu: "Show media" header, a tick per folder. Untick Downloads: its files go away. Hide Media brings the card back.
4. Click a tile: it opens in Photos / Media Player. Right-click: Copy (paste into Explorer pastes the file; paste a PNG into Paint pastes the picture), Show in File Explorer (selects it), Hide (tile goes away).
5. Search box filters by name.

## PR #158: Change Icon… on favorites and tabs
1. Right-click a favorite tile ▸ Change Icon…: the Emoji | Icon picker opens under the tile. Pick an emoji: the tile shows it (crisp, in colour). Relaunch Cra: it's still there.
2. Right-click it again: Use Site Icon is in the menu; pick it and the site's favicon comes back.
3. Right-click a pinned or Today tab's row ▸ Change Icon… ▸ Icon tab ▸ pick a symbol (e.g. the star): the row shows it in black on a light theme and white on a dark one. The command bar's tab results show the same icon.
4. Change Icon… ▸ the trash button: back to the site's icon.
5. Change a tab's icon twice: only the last one shows; %APPDATA% Cra Favicons folder has no leftover custom-… file from the first.

### PR #162: Library ▸ Media preview
1. Library ▸ Media (Show Media on), click a picture tile: the window dims (pages too) and a panel opens over it, about 11 % in from each side; header has ✕ ‹ ›, the file's name and age ("5 minutes ago"), ⋯ and "Open in Photos ↗" (or the app Windows uses for that type).
2. ← / → and ‹ › step through the grid's order and stop at the ends (the buttons dim). Esc, Space, ✕ and a click on the dimmed area close it; the Library's search gets the keyboard back.
3. ⋯: Copy, Show in File Explorer, Hide. Hide moves to the next file (or closes on the last one) and the tile leaves the grid.
4. A video shows its picture with a big ▶; ▶ or Open in … opens it in its app and closes the preview. Space doesn't close a video.
5. Open in … opens the file in that app and closes the preview.

### PR #164: drag files out of the Library
1. Library ▸ Media: drag a picture tile onto the Desktop or an Explorer window: the file is copied there (Explorer's drag picture under the pointer). A plain click still opens the preview.
2. Drag a tile into a page's upload box (e.g. a file-upload test page or Gmail compose): the file attaches.
3. Library ▸ Downloads: drag a finished download out the same way; a click still opens it. Esc during the drag cancels it.

## PR #167: a favorite's Other Color…
1. Right-click a favorite ▸ Tile Color ▸ Other Color…: Windows' colour dialog opens (full, with the custom colour side). With a preset already set, it opens on that colour.
2. Pick a colour and OK: the tile takes it; Tile Color ▸ now shows Custom ticked with its dot. Cancel instead: nothing changes.
3. Use This Color for All Favorites after a custom pick: every favorite in the space takes it.

## Sync #32: imports keep any address (#742)
1. Import from Arc, Firefox, Chrome or Zen a profile whose tabs or bookmarks include an `about:` / `chrome://` page or other non-web address: it comes across as a tab or favorite (it used to be dropped). Only blank and empty addresses are left out.

## Sync #33: import report, Arc site profiles, suggestions
1. Import from Arc: the import finishes with the same tab, favorite and folder counts as before (the importer now reads the sidebar container with the most items, #749). Archived tabs keep their icons.
2. An Arc space with a site set to open in another profile: after import that site still opens in that profile (Arc's site profiles carry over).
3. Import from Firefox or Chrome with one unreadable bookmarks or session file (e.g. locked by the browser): the import still finishes with the rest.
4. Command bar: typing still shows history, tabs and folders as before; nothing new breaks (Windows doesn't show folder rows or the skipped-items report yet).

## PR #178: "Back to Pinned URL" on a pinned tab's icon
1. Pin a tab, then go to another page in it (the slash shows after its icon). Rest the pointer on the icon: the pinned page's icon shows, the slash hides, the icon's square fills, and "Back to Pinned URL" fades in under the title as the title slides up (about a sixth of a second). Move off: it slides back and fades.
2. Hold Ctrl while on the icon: the line says "Separate From Pinned Tab" and the page's own icon shows. Release: it goes back.
3. Hover the body of that row while it isn't the open tab: the slash hides. On the open tab it stays.
4. Windows Settings ▸ Accessibility ▸ Animation effects off: the line appears and goes without sliding. The row's height never changes.

## PR #198: Ctrl+F searches the selected word; find bar button squares
1. On a page with a word that appears twice (e.g. example.com's "domain"), double-click the second one and press Ctrl+F: the bar opens with that word selected in its field and the count says 2/2 (the clicked word is the active match, not the first).
2. Select nothing (click empty page) and Ctrl+F: the bar opens with the last search. Select a whole paragraph and Ctrl+F: also the last search.
3. With the bar's field focused, type something and press Ctrl+F: the typed text is selected, not replaced.
4. Point at ✕, ▼ and ▲: each shows a faint rounded square (white in a dark space, dark in a light one), and clicks anywhere in that 26 DIP square work, not just on the glyph.

## PR #199: Settings rows for command bar counts, Power saving mode, Export Data, archive toast
1. Settings ▸ Advanced ▸ Command bar: Recent tabs (5/10/15/20) and Results (15/20/30) pickers show 5 and 15 at first. Set Recent tabs to 10 with 12+ open tabs: Ctrl+T on an empty bar lists 10 recent tabs (5 in view, scroll or arrows for the rest). Set Results to 30 and type a common word: up to 30 rows.
2. Settings ▸ Advanced ▸ Cra ▸ Power saving mode: Off by default. Set Always, open two browser windows, start a slow page loading in one (e.g. a large download page) and click the other: the loading bar in the window behind stands still (pill or full lit track); bring it forward: it moves again. Off: both move. On battery on a laptop: still only when unplugged (desktop PC: behaves as Off).
3. Settings ▸ Advanced ▸ Cra ▸ Export Data: a Save dialog offers "Cra Data Export.md"; save, open it in Notepad: every space with its pinned and Today tabs as Markdown.
4. Settings ▸ Tabs ▸ Tab Cleanup ▸ "Show a toast when tabs are archived" is checked by default. Uncheck it, set archive after 12 hours, and (with old tabs, or after waiting) let auto-archive run: tabs go to the Archive without the "Auto archived N tabs" toast. Checked again: the toast shows next time.

## PR #200: Rename Tab… on favorites, unread badge, Search... field
1. Right-click a favorite ▸ Rename…: Arc's dark card "Rename Tab…" opens over the window with the name selected. Type a new name, Return: the card goes and the page keeps the keys. Drag that favorite into Pinned: its row shows the new name.
2. Rename… again, empty the field, Rename: the page's title comes back. Rename…, Escape: nothing changes. With a favorite open, the command bar's Rename Tab opens the same card; on a Today tab it still renames in place.
3. Make a Gmail favorite (signed in, something unread): a small red dot sits in the tile's bottom right. Read everything: it fades out (about a third of a second). Same for an X favorite (grey dot, white in a dark space) and WhatsApp Web.
4. Right-click the Gmail favorite: ✓Show Unread Badge at the top. Untick it: the dot goes; tick it: it comes back. Other favorites don't have the item.
5. Close every tab (or open an empty space): the sidebar's address pill shows a magnifier and "Search..." in a slightly heavier, dimmer text; open a page: its address shows from the pill's left edge without the magnifier. Check on a light and a dark space.

## PR #201: F11 full screen, Arc's Esc hint and two-press exit
1. In a browser window with a page open, press F11: the window fills the screen with no frame or taskbar, and a toast at the top right says "To exit full screen, press ⎋." Press F11 again: back to the window, at its old size. Maximize first, then F11 twice: still maximized afterwards. Hold F11 down: it toggles once, no flicker.
2. Full screen, click into the page (not a text field) and press Esc: the toast says "⎋ again to exit fullscreen". Press Esc again within about 5 s: the window leaves full screen and the toast goes. Wait more than 5 s between presses instead: the second only shows the hint again.
3. Full screen on a page that uses Esc (e.g. open a <dialog> or a site's menu that Esc closes): the first Esc closes it, no hint; the next shows the hint.
4. Full screen with the sidebar focused (click a tab row), Esc twice: same as step 2. Start a rename (double-click a tab) and press Esc: the rename ends, no hint.
5. Full screen, open the Library (Ctrl+Shift+L) over a page and press Esc: the Library closes and the window stays full screen. In an empty window (no page), Library open, Esc: leaves full screen at once.
6. Full screen, play a YouTube video in its own full screen and press F11 or Esc: only the video's full screen ends; the window stays full screen.

## PR #202: stacked panes, layouts, Swap Panes and the four-pane grid
1. Make a split of two (Open in Split View). On the right pane's bar, open Split View Options: "Layout" heads a list with Side by Side (ticked) and Stacked, then Separate Tab from Split, Swap Panes, Flip Split View Orientation, Copy Link, Close this Split Pane. Swap Panes: the pages trade places, the left keeps its width (drag the divider to 70/30 first to see it).
2. Add a third pane. Its menu ▸ "One Left, Two Stacked": that pane fills the left half, the other two stack on the right. The tick moves to that row. Drag the divider between the two stacked panes up and down (up/down cursor and a horizontal pill), and the divider between the columns sideways; double-click a divider: all equal again. Restart Cra: the stacks and sizes come back.
3. Swap With ▸ (3+ panes) lists the other panes by title; pick one: they trade places.
4. Press on an empty part of a pane's bar (not a button) and drag it over another pane: the dragged pane takes the focus and the two swap as the pointer crosses; let go: no click fires on the bar.
5. With a split of two side by side, drag a sidebar tab onto the bottom quarter of the right pane: the blue region covers that pane's lower half; let go: the tab stacks under it. Settings ▸ Links ▸ Split View ▸ untick "Stack panes in a split": the split shows as one row again and the Layout section is gone; tick again: the stacks are back.
6. Settings ▸ Links ▸ Split View ▸ tick "Show four panes as a grid" (and untick stacking, or use a split with no stacks). A split of four shows two by two. Drag the middle vertical divider (left/right cursor) and the horizontal one (up/down cursor): columns and rows resize independently. With three panes, drag a fourth tab onto the page's right edge: the preview region is the grid's fourth cell.

## PR #203: toolbar address placement, inactive opaque themes, hex field, Arc pad, grain
1. Settings ▸ Tabs ▸ Address bar to show the toolbar. With the sidebar hidden (sidebar button on the left of the toolbar) the address sits in the middle of the whole bar, not shifted right. Narrow the window until the address meets a button group: it moves aside only as far as needed and shortens with "…". Pin two extensions: the address still centres on the bar.
2. Pick an opaque theme (a preset swatch at full intensity, e.g. a light pastel), then click Calculator: Cra's sidebar gets slightly lighter (dark theme: clearly darker). Click back: original colours. One-colour themes and Arc-imported see-through themes keep their existing inactive look.
3. Theme editor (space menu ▸ Edit Theme Color…): bottom-left of the pad shows the first colour's hex code in a small monospaced tile. Type ff0000, Return: the space turns exactly red. Type "#00f, #0f0": a blue-green gradient. Type "hello", Return or click away: the pad's code comes back, nothing changes.
4. With an Arc for Windows install that has a gradient space, import it, then Edit Theme Color… on that space: the dots sit where Arc's editor shows them (spread on Arc's wheel, not two dots side by side). Click a small dot without moving: nothing changes. Drag it: the set turns.
5. Theme editor grain dial up to full: fine grain appears over the sidebar. Click the dial's centre (Mac only for now) or use an Arc import with sand/denim: the texture changes. Grain at 0: no texture. Check light and dark themes, and at 100 %/150 % display scale the grain looks crisp, not blurred.

## PR #204: a shortcut that moves to another tab closes the command bar (#1428)
1. Open the command bar (Ctrl+T on a page, or Ctrl+L) and, with it open, press Ctrl+Tab or Ctrl+1/Ctrl+2: the window goes to the other tab and the bar closes.
2. With the bar open, press Ctrl+Y (History in a new tab): the bar closes over the new tab.
3. With the bar open, switch space with its shortcut: the bar stays open and lists the new space's tabs.
4. With the bar open, Ctrl+A / Ctrl+C / Ctrl+V in its field: the bar stays.
5. With the bar open, Add Split View: the bar stays open for the new pane, and what you type next goes to that pane.

## PR #205: dark ground for one-colour spaces, grain dial texture
1. Windows in dark mode, a one-colour space (Edit Theme Color… ▸ a single swatch, Auto or Dark): the sidebar is a little darker than before. Click Calculator: it goes darker still (not lighter), as Arc on macOS Dark. Hide the sidebar (Ctrl+S) and bring it out from the edge: the floating sidebar has the same colour as the docked one did.
2. Theme editor: the grain dial's centre shows the texture. Click the centre (don't drag): it changes grain → sand → denim → grain, and the sidebar's grain follows. Dragging on the dots still turns the amount, and a press that starts on the centre never turns it.
3. Pick sand, close the editor, reopen it and move the intensity slider: the texture stays sand.

## PR #206: Dark websites, sites kept light, Dark Website switch
1. Settings ▸ Tabs ▸ Pages: tick Dark websites. With View ▸ Appearance on Dark (or Automatic with Windows in dark app mode), open example.com: it is drawn dark. A site with its own dark mode (e.g. github.com) keeps its own dark look.
2. View ▸ Appearance ▸ Light: example.com goes white again. Automatic: switch Windows' app mode (Settings ▸ Personalization ▸ Colors) and within ~5 s open pages follow.
3. Untick Dark websites: example.com is white again in every mode. Profiles: repeat step 1 in a space on another profile and in a private window.
4. Dark websites on, on example.com open the Site Control Center: a Dark Website row (moon) says On. Click it: the page turns light without a reload and the row says Off; Settings ▸ Tabs ▸ Pages ▸ Sites Kept Light… lists example.com. Click again: dark, and the site leaves the list.
5. In Sites Kept Light…, type wikipedia.org and Add: open en.wikipedia.org, it stays light. Remove it: it goes dark live. The Sites Kept Light… button is disabled while Dark websites is off. Always Keep Sites Active… still edits its own list.

## PR #207: key ring, tab card, more folder icons, Gmail preview
1. Key ring (address in the sidebar, toolbar off): command bar ▸ "Reveal Tab in Sidebar" (or bind a key in Settings ▸ Shortcuts). The pill reads "Search..." with a magnifier and a solid ring sits on the open tab. ↓/↑ walk favorites, pinned rows (a folder is one stop), New Tab, Today, and wrap round. Enter on a tab opens it and the page has the keys; Enter on a folder opens/closes it and the ring stays; Enter on New Tab opens the command bar. Esc ends it (page has the keys). Typing "g" ends it and opens the command bar with "g". Clicking a row or the page ends it. Ctrl+T while ringed: the ring ends and a new tab bar opens. With the toolbar on, Reveal Tab only scrolls to the tab.
2. Tab card: Settings ▸ Tabs ▸ tick "Tab card on hover". Rest on a Today tab ~¼ s: a card beside the sidebar (left of it with the sidebar on the right) with the name (2 lines max), the site, and Pin, Add to Favorites, Split View. Move onto the card: it stays; leave both: it goes. Pin moves the tab to Pinned (button then says Unpin). Split View on another tab opens it beside the open one; on the open tab it adds an empty pane. Scrolling the list or clicking the row closes it. Off: no card. Light and dark Windows mode.
3. More folder icons: Settings ▸ Tabs ▸ "More folder icons". Right-click a folder ▸ Change Icon…: Emoji | Icon picker opens on Emoji; pick 🍕: it shows on the folder's front. Reopen, choose Replace Folder: the emoji takes the folder's place. Icon tab starts with Arc's 24 glyphs. Untick the setting: the emoji disappears and the plain folder (or Arc glyph inside) returns.
4. Gmail preview: Settings ▸ Links ▸ Show Previews ▸ Google Mail (on by default). Rest on a signed-in Gmail favorite: a card hangs from the tile's bottom right with unread mails (sender, age, subject, two lines); click one: it opens in the favorite. The round ＋ opens compose. With nothing unread (or signed out) the "No unread emails, you can exhale! 🍃" card shows. Untick Google Mail: only the name tip. If no mail ever appears while Gmail shows unread in the tab, note it (cookies may not be sent with the background request).

## PR #208: New ChatGPT Message (Ctrl+Alt+G) and ChatGPT's scope texts (#828)
1. With Settings ▸ Advanced ▸ ChatGPT in the Command Bar on (or `"chatGPTInCommandBar": true` in settings.json), press Ctrl+Alt+G: the Ctrl+T bar opens with a green "ChatGPT" pill and "Send a Message…" in the field. Type a question and press Return: chatgpt.com opens with it.
2. Type "chat" in the plain bar: the hint at the field's end reads "Ask ChatGPT"; Tab scopes to it. Typing "youtube" still shows "Search YouTube".
3. With the switch off, Ctrl+Alt+G opens the plain bar.
4. On a keyboard layout where AltGr+G types a character, that character is typed in a page field.

## PR #209: Live Calendar card and Join Meeting
Needs a Google account signed in to calendar.google.com in a space's profile, with a Calendar favorite and a few events today (one with a Meet/Zoom link).
1. Settings ▸ Links ▸ Show Previews lists Google Mail, Google Calendar, Folders; Google Calendar is ticked.
2. Rest on the Calendar favorite: after a moment Arc's Calendar card hangs from the tile, scrolled to the current hour, with a cream now line and today's events (overlapping ones side by side). Past events look dimmed.
3. An event with a call has a Join button; Join opens the call in a new Today tab and closes the card. Clicking an event opens it in the favorite.
4. The gear shows "Last fetch …", Refresh, Disable Live Calendar; Disable turns the card off (favorite then shows its name tip). ＋ opens a new event in the favorite.
5. Right-click the Calendar favorite: Live Calendar ▸ shows status, Refresh, ✓Show Hover Preview; with Live Calendar off it shows Enable Live Calendar.
6. Command bar: type "join" ▸ Join Meeting opens the current or next call today in a new tab (nothing happens with none).
7. Signed out of Google in that profile: the card says to sign in, with Sign In opening the calendar in the favorite.
Risk: the hidden page fetch may need a few seconds on first hover; check the console log for "live calendar fetch complete".

## PR #210: open folders on cards
1. Settings ▸ Tabs ▸ tick "Open folders on cards".
2. An open folder and its tabs sit on a faint rounded card with a hairline edge; the folder name is semibold with a ⌄ after it; closed folders show › and no peek dots.
3. A folder open inside another gets its own smaller-radius card inside the outer one, stepped in; two open folders one after the other have a small gap between cards.
4. Drag a tab into and out of a carded folder: the drop line lands in the right place.
5. Untick the setting: folders return to Arc's flat look.

## PR #211: Reader and extension popups attached to their icon
1. Open a news article (e.g. a Wikipedia article or a BBC story). Press Ctrl+Alt+R (or command bar ▸ Show Reader): the article alone shows over the page in a serif column, with Aa and ✕ round buttons at the top right of the page area. The sidebar and other tabs are unchanged.
2. Aa: change Sans Serif, Larger Text twice, Wide, Sepia: the article restyles at once without jumping to the top. Open Reader in another tab or window: it opens with the same settings.
3. Escape, then Ctrl+Alt+R again, then ✕: each time the page comes back with its scroll and keyboard focus.
4. In Reader, click a link: Reader closes and the tab loads it. Ctrl-click a link: a new tab opens behind, Reader stays. Switch to another tab and back: Reader is still over its page; in a split, it covers only its pane. Resize and move the window: Aa/✕ follow the page's top right.
5. On a page with no article (google.com) or chrome://settings: Ctrl+Alt+R shows "No article to read on this page".
6. On a keyboard layout where AltGr+R types a letter (e.g. Polish), Ctrl+Alt+R in a text field types it rather than opening Reader.
7. Settings ▸ Extensions ▸ Popups: tick "Attach popups to their icon". Click a pinned extension's button (toolbar or sidebar): its popup is a popover with no title bar, an arrow pointing up at the button, rounded corners; near the screen's right edge the body moves in while the arrow stays on the button. Clicking elsewhere or Escape closes it. Untick: Arc's window again. From the Site Control Center's sliders it is always Arc's window.

## PR #212: Capture in Portrait Mode (popover, framed copy, developer bar buttons)
1. On a site with a theme colour (github.com in dark mode, or a page with a coloured toolbar), command bar ▸ "Capture in Portrait Mode": a popover opens beside the page's left edge (inside the page when the window is at the screen's left edge): a dark "Capture in Portrait Mode" button, a preview of the visible page framed in white glass on a gradient of the site's colour, a mark button in the preview's bottom-left corner, then a colour dot, a rainbow slider and a wallpaper dot.
2. Click/drag the slider: the background turns to the slider's colour live, the knob follows the pointer, the website dot loses its ring. Click the website dot: back to the site's colour. Click the wallpaper dot: the background is the desktop picture (with a slideshow or solid-colour desktop the dot is greyed and does nothing).
3. Click the mark button: a slash appears through it (watermark off); click again to turn it back on.
4. Click "Capture in Portrait Mode": the popover closes, "Capture in Progress" then "Screenshot Copied to Clipboard" with Save within a few seconds. Paste into Paint: a 5088 px wide image, the page with rounded corners in a frosted ring, the chosen background, and "Captured with Cra" with the mark centred under it (absent when the watermark was off). Save writes a PNG of a few MB at most.
5. Close and reopen Cra: the popover remembers the last background, slider position and watermark switch (portrait-capture.json in the data folder).
6. Escape, a click on the page, or the command again closes the popover without copying.
7. Developer bar (a localhost or file:// page in Developer Mode): Copy URL, a rule, then a photo and a camera button, another rule, then Console, Network, Inspect. Photo opens the portrait popover; camera copies the plain capture.

## PR #213: Dia's group menu on folder cards
With Settings ▸ Tabs ▸ Open folders on cards on, right-click a folder:
1. Menu reads: Color ▸ | Rename…, Change Icon… | Pin (Unpin when pinned) | New Tab in Group, New Group | Separate Tabs, Duplicate | Copy All Links, Move to ▸ | Close (Today) or Delete (pinned).
2. Color ▸ Blue: the card turns blue-tinted and the name takes blue; pick Blue again: color removed. Other Color… opens Windows' colour dialog and applies the pick.
3. New Tab in Group: the command bar opens; Return on an address opens it as the folder's last tab.
4. New Group makes "Group N" inside with its name field ready; Separate Tabs leaves the tabs loose in place; Duplicate copies the group; Copy All Links copies addresses (one per line) and shows "Copied item links".
5. Pin/Unpin moves the group between Pinned and Today; Close/Delete removes the group and archives its tabs.

## PR #215: typed history, download speed, Share Cra, Search Settings, ChatGPT switch
1. With Firefox (or Zen) installed and some addresses typed in its address bar: Import from Another Browser ▸ Firefox. Afterwards Ctrl+T and type the start of a site you typed there: it completes inline as in Firefox.
2. Start a large download (e.g. a Linux ISO), open Library ▸ Downloads and rest the pointer on its row: after the tip delay a tip shows the speed ("12.3 MB/s") and stays while the progress line updates; the row doesn't flicker. Paused: no tip.
3. Command bar ▸ "Share Cra": a dialog card "Share Cra with a friend" with the message and link. Copy Link: toast "Copied Link", the clipboard holds https://crabrowser.app/move-from-arc?utm_source=cra-app&utm_campaign=share. Share…: Windows' Share window. Close/Esc closes.
4. Settings: a "Search Settings" field over the pane list. Type "power": Power saving mode (Advanced ▸ Cra) is listed. Arrow keys move the selection, Return opens Advanced scrolled to that row, which lights for a moment. Type "toast": Tabs ▸ Tab Cleanup checkbox. Esc clears the field and the pane comes back. "zzz": "No settings match".
5. Settings ▸ Advanced ▸ Command bar has "ChatGPT in the Command Bar" (off). On: typing "chatgpt" then Tab in the command bar scopes to ChatGPT (once the command bar thread's ChatGPT PR is in).

## PR #214: YouTube ads blocked on Standard
1. Settings ▸ Privacy: ad and tracker blocking on. Launch Cra with the console visible: within a minute the log has "Cra: YouTube rules: on, scriptlets N KB, hiding on H hosts, procedural on P" with N > 0 (the first line, before the lists arrive, may read 0 KB). %LOCALAPPDATA%\Cra\Blocklists has youtube-rules-0.txt, youtube-rules-1.txt and youtube-page-scripts.json.
2. Open a new tab on youtube.com (not signed in to Premium): the home grid has no "Sponsored" tiles. Play three or four videos in a row: none starts with a pre-roll ad, and the player has no ad markers on its timeline. Search results show no promoted video.
3. Turn ad and tracker blocking off, open a new YouTube tab: ads can appear again; the log says "YouTube rules: off".
4. Quit and relaunch with blocking on: a YouTube tab restored at launch has no ads from its first load (the kept rules), with no fresh download in the log until the copies are a day old.
5. Other sites (e.g. a news site) still load normally with blocking on.

## PR #217: import list in the Mac's order
1. Import from Another Browser… (and the onboarding import step): browsers are listed Arc, Zen, Chrome, Edge, Firefox, Brave, Opera, Opera GX, Vivaldi, Chromium, Helium, Aside (only those with data show). With none installed, the "didn't find" line names them in that order.

## PR #219: Settings ▸ Icon as a mark on a background
1. Settings ▸ General ▸ App icon: a card with the icon in use (CURRENT ICON, its name, "Segments mark on Sand"), an Icon row (Segments, Original, Mono, Violet) and a Background row (Auto, Sand, Silver, Midnight, Blue, Violet, Forest, Amber, Coral); then Ready-made (Candy … Early Birds) and Your own with Choose Image….
2. Pick Mono, then Amber: the preview shows "Mono on Amber", the Mono and Amber tiles are ringed, the Background row shows Mono on each tile, and every open window's title bar, taskbar button and Alt+Tab show the white C on amber at once.
3. Pick Auto: its tile is half sand, half midnight. With Windows' app mode Light the windows show Mono on Sand; switch Windows to Dark and open a new window: every window shows Mono on Midnight.
4. Pick a ready-made (Neon): the mark and background rows lose their rings, the preview says "Ready-made". Quit and reopen Cra: the pick is kept (HKCU\Software\Cra appIcon).
5. Your own: Choose Image… with a PNG, its tile and the windows show it; Remove goes back to Segments. A stored older pick (midnight, mono, violet) still shows as before.
6. Settings search "background" lists the Background row.

## PR #218 + #220: live folder plugins (QuickJS host, sandbox, store, menus)
1. Launch Cra. Within a few seconds, cra output shows no "live folder plugin:" failures (each bundled plugin loads: GitHub, GitLab, Jira, Azure DevOps, RSS).
2. Space header menu ▸ Live Folders ▸ lists the five plugins. Pick "RSS Feed…": Arc's card asks for an address. Enter `https://hnrss.org/frontpage`, Add Folder. A folder appears, opens, and within ~10 s fills with items and renames itself to the feed's title.
3. Hover the folder row: the refresh glyph shows at its end; its tooltip says "Refresh · Updated …". Click it: it dims while updating.
4. Right-click the folder: the plugin submenu shows "Updated just now", Fetch Interval ▸ (15 minutes ticked), Item Limit/Time Range option groups. Change Item Limit to 5: the folder trims to 5 items.
5. Sign in to github.com in the space's profile, then Live Folders ▸ GitHub: a Pull Requests folder appears and lists your open PRs (or its empty text). Signed out: the warning glyph shows; clicking it opens GitHub's sign-in.
6. Task Manager while a refresh runs: CraPluginHost.exe appears briefly and exits; it never stays running. Details ▸ its "AppContainer" column says Yes.
7. Delete Live Folder: Arc's "Delete your … Live Folder?" card; Delete Folder removes it.
8. Clean up: delete the test folders.

## PR #221: Settings ▸ Live folder plugins, ZIP install, plugin commands
1. Settings ▸ Extensions: under the extensions, "Live folder plugins" lists Azure DevOps, GitHub, GitLab, Jira, RSS Feed, each "Built-in" with a switch on.
2. Turn RSS Feed off: Space menu ▸ Live Folders no longer lists it; an existing RSS folder stays with its tabs but stops refreshing. Turn it back on.
3. Make a test plugin ZIP (manifest.json with id "test.hello", entry main.js returning describe() with folderTitle "Hello", an icon.svg) and Add Plugin…: the card says it doesn't use your browser session; Add Plugin lists it as "Installed plugin". Reload Plugins keeps it.
4. Remove… on it: the card; Remove Plugin sends its folder to the Recycle Bin (check the Bin), and the row goes.
5. Command bar: type "rss folder": "New RSS Live Folder" (or the plugin's command title) shows; Enter asks for the feed address.

## PR #222: recording Backspace and Delete shortcuts (#1360)
1. Settings ▸ Shortcuts, click a command's shortcut field, press Ctrl+Backspace: it records "Ctrl+Backspace". Alt+Shift+Delete records too.
2. Click the field again and press Backspace alone, or Shift+Backspace: the shortcut is removed.
3. Esc (also Shift+Esc) stops recording and leaves the shortcut as it was.

## PR #223: Open Passwords (Ctrl+Alt+P)
1. On a normal window showing https://www.github.com, press Ctrl+Alt+P: a tab opens on chrome://password-manager/passwords searched for "github.com" (no www.).
2. Press Ctrl+Alt+P again from the same page: the existing tab is selected, no second tab.
3. Command bar: type "passwords": Open Passwords lists with Ctrl+Alt+P; Return opens it.
4. In a private window (Ctrl+Shift+N) on any site, press Ctrl+Alt+P: the normal window comes forward with the whole password list (no search), and nothing opens in the private window.
5. Ctrl+P still prints. Settings ▸ Shortcuts lists Open Passwords with Ctrl+Alt+P.

## PR #224: live folder plugin icons and refresh spinner
1. A GitHub or RSS live folder shows the plugin's icon small on the folder glyph's front, in the glyph colour (dark sidebar: light icon; light: dark).
2. The folder's items show the plugin icon instead of the site favicon; a tab given its own icon (Change Icon…) keeps that.
3. Click a folder's refresh button: the glyph turns while it updates and stops when it's back.
4. Switch the space to a dark/light theme: icons follow.

## PR #225: Library gift button, Share Cra ticket, auto-update
1. Library (Ctrl+Shift+L or the command bar): a gift icon at the bottom right of the rail, level with the back arrow, as far in from the right edge as the arrow is from the left. Its tip says "Share Cra with a friend". Clicking it opens the Share Cra sheet over the window, and the Library stays open behind it.
2. Share Cra sheet (also from the command bar, "Share Cra"): dark sheet with Cra's colour mark, a big "Share Cra / with a friend", "Thanks for sharing Cra!", and a ticket with zigzag top and bottom and a green outline. The message and link wrap in full. COPY LINK copies the link and reads COPIED! for 2 seconds. Share… opens Windows' Share window. The X and Esc close it.
3. Updates, CI build (0.0.x): Settings ▸ Advanced ▸ Cra has an "Updates" row saying this copy isn't an installed release. Check for Updates… (also from the command bar) says "Updates come with Cra's installer". The log says "updates: not a release build".
4. Updates, release (only after a windows-v<version> tag is pushed and its release exists): install an older tagged installer, then open Cra and wait 30 seconds. A card says "Cra X is available". Install and Restart shows "Downloading Cra X…", Cra closes, the installer runs without its wizard, and Cra opens again on the new version (Settings ▸ Advanced ▸ Updates shows it). Later: no card again until Cra restarts. Check for Updates… on the newest says "You're up to date".

## PR #226: Unload Tab, faded unloaded tabs, reset pinned tabs, link groups, calls stay awake
1. Open three Today tabs (A, B, C in that order). Right-click B ▸ Unload Tab: nothing visible changes except (step 2) its fade. Open B: it loads again on the page it was on. Right-click a tab you haven't opened since launch: Unload Tab is greyed out.
2. Settings ▸ Tabs ▸ General ▸ tick "Fade Today tabs that aren't loaded": tabs with no page (never opened since launch, or unloaded) show their icon and name at half strength; the open tab never fades. Tick "Fade pinned tabs that aren't loaded": the same for pinned tabs; untick both: everything full strength.
3. With C open, command bar ▸ Unload Tab: the window shows B (the tab shown before that's still loaded), and C fades. Unload in a split: both panes go together.
4. Settings ▸ Tabs ▸ General ▸ tick "Reset pinned tabs when Cra opens". Browse a pinned tab away from its pinned page, quit Cra and start it again: the pinned tab is back on its pinned page. Untick: it stays where you left it.
5. Settings ▸ Links ▸ tick "Group links you Ctrl-click". In a Today tab on a news site, Ctrl-click two links: the tab and the two new ones sit in a folder named after the site. Close tabs until one is left: the folder goes. Tick "Open background tabs below the current tab" (grouping off): Ctrl-clicked links open right below the tab, in order.
6. Settings ▸ Tabs ▸ Memory, 15 minutes. Open a page in a video call (e.g. meet.google.com test call with camera and mic off) and a site you allowed notifications (e.g. a Gmail tab), switch away for longer than the time: neither reloads when you return. A plain page does.

## PR #227: address panel from the sidebar's address (#663)
1. On a page, click the sidebar's address: a narrow panel opens with its top left on the address (not the centred bar), the URL in 13 pt, and its width close to the URL's (350 to 720 DIPs).
2. Type: the rows hang under the field, titles only (no " — address"), and the panel grows down without moving the field.
3. With no tab open, click "Search…": the narrowest panel opens with "Search or enter URL…".
4. With the sidebar on the right, and with the sidebar floated out (hidden, hovered at the edge): the panel still hangs from the address.
5. Ctrl+L and Ctrl+T still open the centred bar.

## PR #228: pull request checks on live folder hover cards
1. With a GitHub live folder signed in, rest the pointer on a pull request row: a card appears with the title, repository and number, a checks line (passing/failing/pending), draft/comments/tasks and labels; failing checks are named.
2. Click the card: the PR opens in that row's tab. Move away: the card hides.
3. Settings ▸ General ▸ Show Previews ▸ untick GitHub Pull Requests: the row shows the plain tab hover card instead. Tick it again.

## PR #229: hidden tabs keep five frames

1. Open `chrome://version` in a tab: the Command Line's `--disable-features` includes `ScalableFrameEviction`.
2. Open 12+ tabs with pages (news sites), click through each, then sit on one tab for 30 s. Windows Task Manager ▸ Details: the Cra GPU process should hold noticeably less than on a build before #229 (Mac saved about 75 MB at 20 tabs).
3. Switching back to one of the last five tabs is instant; an older tab redraws its page (a brief repaint is expected).

## PR #230: Air Traffic Control for link tabs and redirects (#868), typed counts (#667)
Setup: Settings ▸ Tabs ▸ Air Traffic Control, add a route github.com → a second space "Work".
1. In another space, Ctrl+click a github.com link: the tab opens in Work, behind and unread. A plain click on a link that opens a new tab (target=_blank) to github.com moves the window to Work.
2. In another space, Ctrl+T and type a redirector to github.com (e.g. http://github.io or a google.com/url?q=https://github.com link): the new tab moves to Work once, and the window follows.
3. Ctrl+L on a tab in another space and enter github.com: it loads in that tab and stays put.
4. From another app (e.g. a link in Mail) to a redirector to github.com: it lands in Work.
5. Typed completion: type "github.com" three times with Ctrl+T, then type "gi": the field completes to github.com. In a space on another profile it doesn't complete from Work's count.

## PR #231: update banner, Cra updated! card, New/Stable channels

Needs two published `windows-v` releases (or a local feed). Install the older one first.
1. Launch the older version and wait about 30 s. Expected: no dialog. The update downloads quietly, then the sidebar's bottom shows the "ready" banner (heart + download glyph). Hovering it shows ✕, and ✕ hides it.
2. Hide the sidebar while an update is ready. Expected: a toast says the update is ready.
3. Click the banner. Expected: Cra closes, the installer runs silently, and Cra opens again on the new version.
4. First launch after the update. Expected: the "Cra updated!" card with release notes, sponsor and star rows. Each row opens its page in a new tab, and ✕ closes the card. Relaunch: the card is gone.
5. Settings ▸ Advanced ▸ Cra ▸ Update channel: switch to Stable. Expected: it rechecks against appcast-stable-windows.xml, and a release not yet promoted is not offered. Run the "Promote a Windows release to Stable" workflow with that version, then Check for Updates…. Expected: now offered.
6. Check for Updates… while an update is already ready. Expected: it offers to install right away.

## PR #232: command bar holds arrowed rows, bounces into a scope
1. Ctrl+T, type "weath" quickly, then press Down twice before the suggestions settle: the rows stay put and the selection stays on the row you arrowed to as Google's answer arrives.
2. Type another letter: the list refreshes and the selection goes back to the top.
3. Type "youtube" and press Tab: the bar dips slightly and springs back, and YouTube's red washes through it and fades within about a second. Backspace out: it dips again, no colour.
4. Ctrl+Alt+G (ChatGPT scope): the bar dips once as it scopes.

## PR #233: update banner heart animation and space colours

With an update ready (see PR #231's steps):
1. The ready card appears. Expected: about 0.25 s later, the heart's knocked-out arrow lifts, dips and springs back while a heart-shaped ripple grows and fades (2 s). Then it rests.
2. Hover the card. Expected: the fill brightens, ✕ shows, and the heart animation loops until the pointer leaves.
3. Switch spaces: purple, green, a pale yellow, and a dark theme. Expected: the heart, row icons and chevrons take the space's colour. On light spaces the text is a dark tint of it and the icons stay readable on yellow. Over a dark space the card is a faint white with the sidebar's text.
4. Compare the "Cra updated!" card's tiles and icons with the Mac's in the same space.
5. (PR #232, history titles) Open a Linear issue (or any app that sets its title after load): Ctrl+T and type a word of the issue's title: the history row shows the issue's title, not just "Linear". A Gmail tab whose title later turns "(3) Inbox" keeps its history title.

## PR #234: "Cra updated!" card sparkles and pop-in

1. First launch after an update (PR #231 step 4). Expected: the card pops in from slightly smaller and tilted, settling with a small overshoot in under a second, while it fades in.
2. Expected: five small four-point stars past "Cra updated!" twinkle in turn (growing and brightening every 1.6 s), in the space's colour. The big one sits just past the "!", and none of them cover the ✕.

## Fixes after the 13 Dec test (PRs #236 to #239): recheck first next time
1. #236: open Share Cra from the Library's gift button and from the command bar. The ticket and its outline show, Copy Link works, and Cra stays up.
2. #237: theme a space #FF0000 + #F3B500 with the hex field, restart, open Ctrl+T and type. Cra stays up.
3. #238: with Ctrl+T open, Ctrl+Tab and Ctrl+1 move to the tab and close the bar. Ctrl+A/C/V/X/Z edit the text, Ctrl+Return and Alt+Return still open in the background and in Split View, and Ctrl+J/K move the row.
4. #239: with Windows dark and Dark websites off, info.cern.ch and a bare file:// page are white with black text. Note the exit code each live folder plugin error shows, from a folder build and from an installed copy.
5. Still open from 13 Dec, to look at again with details:
   - #201 Esc in a dialog arms the hint: note whether it was a <dialog> or an alert().
   - #199 and #227 bar heights and scroll.
   - #215 Search Settings scroll.
   - #211 Reader strip.
   - #198 Ctrl+F with a paragraph selected.
   - #226 split row fade.
   - Export Data's Today heading.
   - Then the sections below #198, which were not reached.
