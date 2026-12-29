// CraCEFWin: the C surface Swift uses to drive Chromium (CEF) on Windows, the counterpart of
// Sources/CraCEF/include/CraCEF.h. Each page is a Win32 child window of a top-level HWND.
//
// Everything here runs on the main (UI) thread, as on macOS: CEF's work is pumped from the
// app's own message loop (CefSettings.external_message_pump), so every callback below arrives
// on the main thread too, and a callback may call back into this API.
//
// Strings are UTF-8 and only valid for the duration of the call that passes them.
#pragma once

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct CraBrowser CraBrowser;

// MARK: - Runtime

typedef struct CraCEFSettings {
    /// CraHelper.exe, which every Chromium subprocess runs.
    const char *helper_path;
    /// The profile folder (root_cache_path and the Default profile's parent).
    const char *cache_root;
    /// chrome_debug.log goes here; NULL leaves CEF's default.
    const char *log_path;
    /// Appended to the user agent ("Cra/1.0"); NULL for none.
    const char *user_agent_product;
    /// Chromium's locale ("de", "en-GB"), ChromiumLocale's pick; NULL leaves CEF's en-US.
    const char *locale;
} CraCEFSettings;

/// Runs a Chromium subprocess when this process is one (CraHelper.exe calls it first thing);
/// returns its exit code, or -1 in the browser process.
int cra_cef_execute_process(void);

/// 1 when Chromium started. 0 when it did not; then cra_cef_another_instance_was_notified()
/// says whether another Cra already runs on this profile and was handed this launch.
int cra_cef_initialize(const CraCEFSettings *settings);
int cra_cef_another_instance_was_notified(void);

/// Another Cra launch was handed to this one (Chromium's process singleton): the arguments on
/// its command line (its switches left out), UTF-8.
typedef void (*CraRelaunchHandler)(void *context, const char *const *arguments, size_t count);
void cra_cef_set_relaunch_handler(void *context, CraRelaunchHandler handler);

/// Closes every browser, pumps until Chromium has let go of them (at most a few seconds) and
/// shuts Chromium down. Call once, when the app quits.
void cra_cef_shutdown(void);
/// Opens `<folder>\\lockfile` (UTF-8 path) for writing and closes it: 0 no such file, 1 it opened,
/// 2 another process holds it (a running Chromium's process singleton), 3 another error.
int cra_cef_data_folder_lock_state(const char *folder);
int cra_cef_live_browser_count(void);
/// The last private window closed: the next private page starts a fresh off-the-record profile.
void cra_cef_end_incognito_session(void);
/// Static strings, "156.0.8078.80" and "156.0.15+g…".
const char *cra_cef_chromium_version(void);
const char *cra_cef_version(void);

// MARK: - Extensions

/// A page Chromium opened in a window of its own (an extension's options page from
/// chrome://extensions, its chrome.tabs.create or windows.create, its welcome page): `url`, and
/// the Chromium profile folder it runs in ("Default" or "Profile <id>"). Chromium's window is
/// hidden and closed; Cra opens the page as a tab. Chrome's empty New Tab window (opened after
/// a Web Store install) is closed without a call. Called after the navigation, on the main thread.
typedef void (*CraStrayPageHandler)(void *context, const char *url, const char *profile);
void cra_cef_set_stray_page_handler(void *context, CraStrayPageHandler handler);

/// A loaded profile's extensions.settings changed (an install, a switch in chrome://extensions,
/// a removal): once for a burst of changes.
typedef void (*CraExtensionsChangedHandler)(void *context);
void cra_cef_set_extensions_changed_handler(void *context, CraExtensionsChangedHandler handler);

/// Cra's own unpacked extension folders (Extensions/ in its data folder, CraCore's
/// ExtensionFolders), comma-separated, for --load-extension. Before cra_cef_initialize; NULL or
/// "" loads none. Stock CEF loads them in every profile (the Mac's build picks the profiles).
void cra_cef_set_extension_folders(const char *comma_separated);

/// Third-party ad and tracker blocking (Sources/CraCEF/CraContentBlocker.h, the Mac's matcher):
/// on or off live, for every page. The list is read from `path` (a domain or hosts-file line
/// each) on a thread of its own; blocking starts once it's in.
void cra_cef_set_content_blocking(int enabled);
void cra_cef_load_blocked_domains(const char *path);
/// The domains on the list read so far (0 until it's in).
int cra_cef_blocked_domain_count(void);
/// The whole list at once, a domain or hosts-file line each (Settings ▸ Privacy ▸ Block lists:
/// Cra's own and every added list, CraCore's BlocklistStore). Parsed on the calling thread, then
/// it replaces the set pages are checked against.
void cra_cef_set_blocked_domains(const char *text);
void cra_cef_set_paused_hosts(const char *text);

/// Chrome's "Always use secure connections" (HTTPS-only mode) on every profile, private windows
/// included; profiles that load later get it too.
void cra_cef_set_https_only(int enabled);

/// View ▸ Appearance, the light or dark websites see on every profile, private windows included:
/// 0 Windows' own app mode, 1 light, 2 dark (`WebsiteAppearance.chromiumMode`).
void cra_cef_set_website_appearance(int mode);

/// Settings ▸ Tabs ▸ Dark websites (CraCore DarkWebsites): Chromium's per-profile
/// `webkit.webprefs.force_dark_mode_enabled` in every profile, so a page with no dark look of
/// its own is drawn dark. Nonzero while the switch is on and websites are dark. Safe to call
/// often: it writes only when the value changes.
void cra_cef_set_force_dark(int enabled);

/// Settings ▸ Profiles ▸ Download location (Arc's, per profile): one line per profile that chose
/// something, "<Chromium folder>\t<folder>\t<1 to ask where to save>" (`DownloadLocation.bridgeLines`),
/// the Chromium folder "Default" or "Profile <id>". A profile not listed, or whose folder is
/// empty or gone, saves to the user's Downloads folder; asking shows Windows' Save dialog there.
/// Private windows follow Default. Replaces the whole list; safe from the UI thread.
void cra_cef_set_download_locations(const char *lines);

/// Arc's "Allow window dragging from the top of webpages": a plain left press within `band` DIPs
/// of a page's top (less `trailing_inset` DIPs at its right edge, for the scrollbar), over the
/// ordinary arrow, moves the window once the pointer passes Windows' drag distance; the page gets
/// the release. A band of 0 turns it off. Not in the Peek's card, which its bar moves.
void cra_cef_set_page_top_drag(double band, double trailing_inset);

/// Chromium's secure DNS in Local State: `name` is "dns_over_https.mode" or
/// "dns_over_https.templates". NULL before Chromium is ready or when nothing set it; the string
/// lasts until the next call.
const char *cra_cef_secure_dns_preference(const char *name);
/// 1 when a policy sets secure DNS, so Settings can't change it.
int cra_cef_secure_dns_is_managed(void);
/// Writes both prefs; 0 when Chromium refused (not ready, managed, write failed).
int cra_cef_set_secure_dns(const char *mode, const char *templates);

/// JavaScript every page's main frame runs as each navigation commits, from then on ("" for
/// none): Block Cookie Banners' stylesheet (CookieBanners.pageScript). Pages already open get it
/// at their next load, as on the Mac.
void cra_cef_set_page_start_script(const char *script);

/// A script in each new main-frame JavaScript context, before the page's own scripts. Set once
/// on the UI thread before creating pages; the renderer gets a snapshot with each browser.
void cra_cef_set_document_start_script(const char *script);

/// The page menu's "Open Link in New Tab": nonzero opens the tab behind the page (Arc, the
/// default), 0 switches to it (Settings ▸ Tabs, LinkMenu). Ctrl-clicks are unaffected.
void cra_cef_set_link_menu_background(int background);

/// A profile preference as JSON, live from Chromium: Default's for a NULL or empty
/// `profile_path`, else that loaded profile's. NULL before Chromium (or that profile) has
/// loaded, while quitting, or for a preference it doesn't have. Free with cra_data_free.
char *cra_cef_preference_json(const char *profile_path, const char *name);

/// Sets a profile preference from JSON, as its settings page would: same profiles as above. 1 once Chromium took it.
int cra_cef_set_preference_json(const char *profile_path, const char *name, const char *json);

/// An Explorer window on the file's folder with the file selected (Finder's "Show in Finder").
/// Reuses a window already open on that folder, as Explorer's own "Open file location" does.
void cra_shell_show_in_folder(const char *path);
/// The name Windows gives the app that opens the file (Photos, Media Player), UTF-8 into `out`
/// (`capacity` bytes): Library ▸ Media's "Open in …". 1 when Windows names one.
int cra_shell_default_app_name(const char *path, char *out, size_t capacity);
/// Drags the file out as Explorer does (its picture under the pointer, CF_HDROP and the shell's
/// own formats): into Explorer, a mail, another app or a page's upload. Call while the mouse
/// button that started it is still down; runs its own loop until the drop. 1 when it was dropped
/// somewhere, 0 when it was let go nowhere or cancelled with Esc, -1 when it couldn't start.
int cra_drag_file_out(const char *path);

/// Hides Chrome's download-started animation (a download glyph that would fly from the page's
/// top left to the toolbar Cra hides) for the next two seconds. Call when a download starts.
void cra_hide_download_started_animation(void);

// MARK: - Shell

/// UTF-8 text on the clipboard. 1 on success.
int cra_clipboard_set_text(const char *text);
/// The clipboard's text (CF_UNICODETEXT) as UTF-8, or NULL when it holds none. Free with cra_data_free.
char *cra_clipboard_text(void);
/// A PNG on the clipboard, as "PNG" (what browsers and Office paste) and as a bitmap (CF_DIB,
/// for Paint and the rest). 1 on success.
int cra_clipboard_set_png(const uint8_t *png, size_t length);
/// `cra_clipboard_set_file`, with a PNG's bytes as a picture too (PNG and CF_DIB), all in one
/// clipboard write: Library ▸ Media's Copy of a PNG. 1 on success.
int cra_clipboard_set_file_and_png(const char *path, const uint8_t *png, size_t png_length);
/// Windows' Share window for a link (`title` may be NULL), over `owner` (an HWND). 1 when it opened.
int cra_share_link(uintptr_t owner, const char *url, const char *title);
/// One Share attempt: 1 opened, 2 Share's server is temporarily busy, 0 another failure.
/// The legacy cra_share_link entry still returns only 0 or 1.
int cra_share_link_attempt(uintptr_t owner, const char *url, const char *title);
/// 1 when DWM cloaks the foreground window: it holds the front and draws nothing, as a dead
/// Windows Share sheet did once Cra took the front back. (A working sheet's CoreWindow reports
/// layered alpha 0 too, so alpha can't tell a dead sheet from a live one: PR #37's PC test.)
int cra_foreground_draws_nothing(void);
/// A native menu at the pointer, owned by `owner` (an HWND): `titles[i]` is item i, and NULL or
/// "" a separator; `disabled` (NULL for none) greys item i where `disabled[i]` isn't 0. Returns at
/// once: the menu opens from the message loop, never inside the event that asked for it. `done` is
/// then called once with `context` and the chosen item's index plus one, 0 when none was chosen.
typedef void (*CraMenuResult)(void *context, int chosen);
void cra_popup_menu(uintptr_t owner, const char *const *titles, const uint8_t *disabled, size_t count, void *context, CraMenuResult done);
/// Windows 11's rounded corners and border off for `window` (an HWND): a bar that continues the
/// page above it (the Zap shelf). Nothing on Windows 10, whose windows are square.
void cra_window_set_square(uintptr_t window);
/// `window`'s frame (an HWND) drawn dark, `ground` where it has any width and `rim` as the line round it (both
/// 0xRRGGBB), in place of Windows' light ones. 1 when Windows draws that line (Windows 11), else 0.
int cra_window_paint_dark_frame(uintptr_t window, uint32_t ground, uint32_t rim);
/// Keeps `window` (an HWND of Cra's) out of sight while it is shown, drawing and taking keys as usual
/// (DWM's cloak), or with 0 lets it be seen, once the frame it has handed over is composed.
void cra_window_set_cloaked(uintptr_t window, int cloaked);
/// `window` (an HWND of Cra's, on the calling thread) never becomes the active window or takes the keyboard, whoever
/// asks: a click, or XAML, which gives its content the focus once a press on it is over. It still gets the mouse.
void cra_window_never_activate(uintptr_t window);
/// What `window` (an HWND of this thread's) and the windows inside it show where nothing has been drawn yet: `rgb`
/// (0xRRGGBB) in place of Windows' white. Redraws them.
void cra_window_set_fill(uintptr_t window, uint32_t rgb);
/// A line a pixel wide round `window` (an HWND of this thread's that has a window region, and is on screen), black at
/// `alpha` of 255, in a window of its own just under it. Call it again after a new size, place or region; 0 takes it
/// away, which hiding or closing the window needs too.
void cra_window_set_edge(uintptr_t window, int alpha);
/// Windows' folder picker titled `title`, over `owner` (an HWND). The chosen folder's path goes
/// to `out` (UTF-8, `capacity` bytes). 1 when a folder was chosen. Modal.
int cra_pick_folder_dialog(uintptr_t owner, const char *title, char *out, size_t capacity);
/// The same for one existing file (Settings ▸ Privacy ▸ Block lists ▸ Choose File…).
int cra_pick_file_dialog(uintptr_t owner, const char *title, char *out, size_t capacity);
/// One existing file matching a named shell filter (for example "*.html;*.htm"). Modal.
int cra_pick_file_dialog_filtered(uintptr_t owner, const char *title, const char *filter_name, const char *extensions, char *out, size_t capacity);
/// Whether a top-level window is on the virtual desktop the user is on (Task View): 1 yes, 0 no,
/// -1 when Windows couldn't say. Not from inside a message another process sent (COM refuses).
int cra_window_on_current_desktop(uintptr_t hwnd);
/// The file itself on the clipboard, as Explorer's Copy puts it (CF_HDROP): it pastes into
/// Explorer, Mail or a chat. 1 when it's there.
int cra_clipboard_set_file(const char *path);
/// The file into the Recycle Bin, without asking. 1 when it went.
int cra_shell_recycle(const char *path);
/// The user's Downloads folder (wherever they moved it), UTF-8 into `out`. 1 when known.
int cra_downloads_folder(char *out, size_t capacity);
/// Cra.exe's product version ("1.2.3") from its version information into `out`; 0 without it.
/// A local build says "0.0.0" (Resources/Cra.rc).
int cra_app_version(char *out, size_t capacity);
/// Windows' colour dialog (Other Color… on a favorite's Tile Color ▸, the Mac's NSColorPanel),
/// opened on `initial` (0xRRGGBB, or -1 for none). The picked colour goes to `out` as 0xRRGGBB;
/// 1 when one was picked. Modal.
int cra_choose_color(uintptr_t owner, int initial, uint32_t *out);
/// Windows' Save dialog for a PNG, in Downloads, suggesting `file_name`. The chosen path goes to
/// `out` (UTF-8, `capacity` bytes). 1 when a path was chosen. Modal.
int cra_save_png_dialog(uintptr_t owner, const char *title, const char *file_name, char *out, size_t capacity);
/// The same dialog for any one kind of file: `type_name` ("Bookmarks file") and its `extension`
/// ("html", without the dot).
int cra_save_file_dialog(uintptr_t owner, const char *title, const char *file_name, const char *type_name,
                         const char *extension, char *out, size_t capacity);
/// The same dialog offering `count` kinds of file (`type_names[i]`, `extensions[i]`), the first
/// selected; `chosen_type` gets the index of the one selected when the person saved.
int cra_save_file_dialog_types(uintptr_t owner, const char *title, const char *file_name, const char *const *type_names,
                               const char *const *extensions, size_t count, char *out, size_t capacity, int *chosen_type);

// MARK: - Overlays

/// The Peek's windows beside its card (CraOverlay.cpp). Each is a borderless window owned by
/// `owner` (an HWND), so it stays over that window, never takes the front and isn't on the taskbar.
typedef void (*CraOverlayClicked)(void *context);
typedef void (*CraButtonClicked)(void *context, int index);

/// A window filled with `rgb` (0xRRGGBB) at `alpha` (1–255, never 0: a press of any mouse button
/// on it calls `clicked`). The Peek's veil over the page and its click catcher over the sidebar.
/// Shown by cra_overlay_place.
uintptr_t cra_overlay_create(uintptr_t owner, uint32_t rgb, int alpha, void *context, CraOverlayClicked clicked);
void cra_overlay_set_alpha(uintptr_t overlay, int alpha);
/// Screen pixels; `insert_after` the window it goes just below (0: in front of its owner's other
/// windows), as SetWindowPos takes it.
void cra_overlay_place(uintptr_t overlay, int x, int y, int width, int height, uintptr_t insert_after);
void cra_overlay_destroy(uintptr_t overlay);

/// Round buttons on a transparent window (the Peek's Close, Expand and Add To Split): `glyphs[i]`
/// is button i's Segoe Fluent Icons character (UTF-8), `tips[i]` its tooltip. A click on one
/// calls `clicked` with its index, which may destroy the window.
uintptr_t cra_round_buttons_create(uintptr_t owner, const char *const *glyphs, const char *const *tips, size_t count, void *context,
                                   CraButtonClicked clicked);
/// The window at `x, y, width, height` (screen pixels) and each button at `rects` (x, y, width,
/// height a button, physical pixels in the window), drawn in `fill` with `ink` glyphs (0xRRGGBB)
/// at `scale` pixels a DIP; `insert_after` as for cra_overlay_place.
void cra_round_buttons_place(uintptr_t window, int x, int y, int width, int height, const int32_t *rects, size_t count, uint32_t fill,
                             uint32_t ink, double scale, uintptr_t insert_after);
/// Button `index` widens to the right into a pill in `fill` with `text` after its glyph (`glyph`,
/// or its own when NULL), in `ink` (CraCore PeekCloseHold: the Peek's Close as Arc's red Confirm);
/// -1 makes every button round again. The window grows by the pill's extra width, its left edge
/// staying put.
void cra_round_buttons_set_pill(uintptr_t window, int index, const char *glyph, const char *text, uint32_t fill, uint32_t ink);
void cra_round_buttons_destroy(uintptr_t window);

// MARK: - Loading bar

/// Arc's loading bar over the top middle of a browser window (CraLoadingBar.cpp): a borderless
/// window owned by `owner` (an HWND) that the mouse goes through. Hidden until drawn.
uintptr_t cra_loading_bar_create(uintptr_t owner);
/// One frame (CraCore's LoadingIndicator.Frame) in a window at `x, y, width, height` (screen
/// pixels): the track `track_width` × `bar_height` DIPs (`scale` pixels a DIP), centred, at
/// `opacity`, in `ink` (0xRRGGBB). `lit` lights all of it at `bright_alpha`; otherwise it is at
/// `track_alpha` with a bright segment from `segment_start` to `segment_end` (0...1 of the track,
/// -1 for none). Shows the window.
void cra_loading_bar_draw(uintptr_t bar, int x, int y, int width, int height, double scale, double track_width,
                          double bar_height, double opacity, int lit, double segment_start, double segment_end,
                          uint32_t ink, double bright_alpha, double track_alpha);
void cra_loading_bar_hide(uintptr_t bar);
void cra_loading_bar_destroy(uintptr_t bar);

/// The startup band shares the loading bar's click-through window class. One alpha per
/// client row. Draw returns zero if the owner has gone away, resized or minimized.
uintptr_t cra_shimmer_create(uintptr_t owner, int width, int height, const uint8_t *rows);
int cra_shimmer_draw(uintptr_t band, int source, int top, int count);
void cra_shimmer_destroy(uintptr_t band);

/// A drag on unused sidebar space passes to Windows' normal title-bar move loop.
void cra_window_drag_from_sidebar(uintptr_t owner);

// MARK: - Link preview

/// Arc's link preview at a page's bottom left (CraLinkPreview.cpp): a borderless layered window
/// owned by `owner` (an HWND) that the mouse goes through. Hidden until shown.
uintptr_t cra_link_preview_create(uintptr_t owner);
/// The capsule with its bottom left at `left, bottom` (screen pixels), at most `max_width` DIPs
/// wide at `scale` pixels a DIP: `lead`, `emphasis` and `trail` (UTF-8) side by side, the first
/// and last in `dim`, `emphasis` in `bright`, on `fill` (0xRRGGBB); an address too long is cut
/// in its middle. Shows the window, at the opacity last set (0 until then).
void cra_link_preview_show(uintptr_t preview, int left, int bottom, double max_width, double scale, const char *lead,
                           const char *emphasis, const char *trail, uint32_t fill, uint32_t dim, uint32_t bright);
/// 0 to 1: a frame of its fade (CraCore's LinkPreviewFade), or the opacity the next show has.
void cra_link_preview_set_opacity(uintptr_t preview, double opacity);
void cra_link_preview_hide(uintptr_t preview);
void cra_link_preview_destroy(uintptr_t preview);

// MARK: - Resize strip

/// The docked sidebar's edge (CraResizeStrip.cpp): an unseen window owned by `owner` (an HWND)
/// with the left-right pointer. A press on it calls `dragged` with `phase` 0, each move while
/// held 1, and the end (let go, or the mouse taken away) 2, with the pointer's screen x and the
/// message time in seconds.
typedef void (*CraStripDragged)(void *context, int phase, int screen_x, double seconds);
uintptr_t cra_resize_strip_create(uintptr_t owner, void *context, CraStripDragged dragged);
/// Screen pixels; a width or height of 0 hides it.
void cra_resize_strip_place(uintptr_t strip, int x, int y, int width, int height);
void cra_resize_strip_destroy(uintptr_t strip);

// MARK: - Arc tips

/// Arc's hover tip (CraTooltip.cpp): one topmost window the mouse goes through, in the space's
/// tones (0xRRGGBB each).
typedef struct CraArcTipColors {
    uint32_t fill, title, cap, cap_glyph, cap_edge, ring;
} CraArcTipColors;

/// The tip's text in DIPs: its one-line width (past `max_width` the caller wraps it) and its
/// height wrapped at `max_width`; each of `count` keys' glyph width into `key_widths`.
void cra_arc_tip_measure(const char *text, double max_width, const char *const *keys, size_t count, double *text_width,
                         double *text_height, double *key_widths);
/// Shows the tip at `x, y` (screen pixels), `width` × `height` DIPs at `scale` pixels a DIP,
/// `corner` its radius: the text 10 DIPs in, `text_width` wide, then the caps `cap_widths` wide.
/// `badge` (a space icon's profile name, or NULL) goes in a pill `badge_width` DIPs wide from
/// `badge_x`, before the caps: a smiling avatar, then the name, in the caps' colours.
/// A pointed leading corner is 1 above or 2 below. Set bit i for a pressed keycap.
void cra_arc_tip_show(int x, int y, double width, double height, double scale, double corner, const char *text,
                      double text_width, const char *const *keys, const double *cap_widths, size_t count,
                      const char *badge, double badge_x, double badge_width, const CraArcTipColors *colors,
                      int pointed, uint32_t pressed, uint8_t opacity);
/// A pill's name `name` in DIPs at its 11 DIP medium font.
double cra_arc_tip_measure_badge(const char *name);
void cra_arc_tip_hide(void);

// MARK: - Download flight

/// Arc's download flight (CraDownloadFlight.cpp): a small borderless window owned by `owner` (an
/// HWND) that the mouse goes through. Hidden until drawn.
uintptr_t cra_download_flight_create(uintptr_t owner);
/// One frame (CraCore's DownloadFlightPath.Frame), in screen pixels: the glyph `diameter` wide
/// centred on `center_x, center_y`, its arrow turned `angle` radians (y down: 0 ↓, −π/4 ↘), at
/// `opacity`, with a `glow` pixel blue glow around it. Moves and shows the window.
void cra_download_flight_draw(uintptr_t flight, int center_x, int center_y, double diameter, double angle,
                              double opacity, double glow);
void cra_download_flight_destroy(uintptr_t flight);

// MARK: - Images

/// A decoded image: premultiplied BGRA, top-down, `width * 4` bytes a row (a XAML
/// WriteableBitmap's layout). Free with cra_image_free.
typedef struct CraImage {
    int32_t width;
    int32_t height;
    uint8_t *pixels;
} CraImage;

/// PNG, ICO, JPEG, GIF or BMP bytes. `side` > 0 scales the image to `side` × `side`; 0 keeps
/// its size, shrunk to fit 256 × 256. 1 on success. Any thread.
int cra_image_decode(const uint8_t *bytes, size_t length, int side, CraImage *out);
/// The same at its own size, shrunk (its shape kept) only past `max_side` pixels a side: a page
/// screenshot or the desktop wallpaper for Capture in Portrait Mode. 1 on success. Any thread.
int cra_image_decode_fit(const uint8_t *bytes, size_t length, int max_side, CraImage *out);
/// A site's icon file (PNG, ICO, JPEG, GIF, WebP or BMP), shrunk (its shape kept) only past `max_side` pixels a side:
/// the widest of the sizes an .ico holds, passing over any that claims more than 1024 pixels a side. 1 on success. Any thread.
int cra_site_icon_decode(const uint8_t *bytes, size_t length, int max_side, CraImage *out);
/// An SVG icon drawn into a `side` × `side` square, its shape kept. 1 on success. Any thread.
int cra_svg_render(const uint8_t *bytes, size_t length, int side, CraImage *out);
/// The numeric addresses `host` resolves to ("192.168.1.1", "fe80::1%4"), one a line; NULL when it doesn't resolve.
/// Free with cra_data_free. Blocks on the resolver: never the UI thread.
char *cra_host_addresses(const char *host);
/// Straight RGBA, top-down, `width * 4` bytes a row, as a compressed PNG file (WIC's encoder):
/// Capture in Portrait Mode's 5088 px image, which CraCore's stored-deflate PNGFile would leave
/// tens of megabytes. A buffer to free with cra_data_free and its length, or NULL. Any thread.
uint8_t *cra_png_encode(const uint8_t *rgba, int width, int height, size_t *out_length);
/// Premultiplied BGRA, top-down, `width * 4` bytes a row (a decoded CraImage), laid on white and
/// written as a JPEG at `quality` (0...1; WIC's encoder): the home page's background pictures
/// copied into the data folder. A buffer to free with cra_data_free and its length, or NULL.
/// Any thread.
uint8_t *cra_jpeg_encode(const uint8_t *bgra, int width, int height, float quality, size_t *out_length);
/// Explorer's picture of a file, fitting `side` × `side` pixels: a preview of a picture or a
/// document when it has one, else its icon; for a path that doesn't exist (yet), the icon of
/// its file type. 1 on success. Any thread, and slow for a big file: not the UI thread.
int cra_shell_file_image(const char *path, int side, CraImage *out);
void cra_image_free(CraImage *image);
/// `text` (an emoji) drawn in colour, centred in a `side` × `side` pixel square (CraEmoji.cpp),
/// for the space dock to fade. 1 on success; free with cra_image_free. Any thread.
int cra_emoji_render(const char *text, int side, CraImage *out);
/// `text` (a Segoe Fluent Icons glyph, Segoe MDL2 Assets on Windows 10) drawn in black the same
/// way: a symbol picked as a tab's custom icon (Change Icon…). 1 on success. Any thread.
int cra_symbol_render(const char *text, int side, CraImage *out);
/// `text` on one line in Segoe UI Variable Text (Segoe UI on Windows 10) at `size` pixels and
/// DirectWrite weight `weight` (400 regular, 600 semibold), black on clear, in a bitmap as big as
/// the line: Capture in Portrait Mode's "Captured with Cra". 1 on success. Any thread.
int cra_text_render(const char *text, float size, int weight, CraImage *out);
/// A window icon (HICON) of premultiplied BGRA pixels, top-down, `width * 4` bytes a row (a
/// CraImage's): for WM_SETICON, the app icon picked in Settings ▸ General. 0 on failure. Free
/// with cra_icon_destroy once no window shows it.
uintptr_t cra_icon_from_pixels(const uint8_t *bgra, int width, int height);
void cra_icon_destroy(uintptr_t icon);

// MARK: - Stored data

/// Another browser's and Cra's own Chromium data, for importing passwords and sign-ins
/// (CraData.cpp). Plain Win32 and Windows' own SQLite (winsqlite3); nothing here touches CEF.
/// Any thread, one database handle at a time.

/// Unwraps `data` with DPAPI for the signed-in user (CryptUnprotectData): the key a Chromium
/// browser keeps in Local State, or a value from before Chrome 80. A buffer to free with
/// cra_data_free and its length, or NULL.
uint8_t *cra_dpapi_unprotect(const uint8_t *data, size_t length, size_t *out_length);
void cra_data_free(void *buffer);

typedef struct CraSQLite CraSQLite;
typedef struct CraSQLiteStatement CraSQLiteStatement;

/// Opens a database read-write (`create` also makes it); NULL when it can't. A busy database
/// waits up to 500 ms.
CraSQLite *cra_sqlite_open(const char *path, int create);
/// Opens a database read-only and takes no locks (SQLite's `immutable`), for one Chromium holds locked while it runs.
CraSQLite *cra_sqlite_open_immutable(const char *path);
void cra_sqlite_close(CraSQLite *db);
/// Runs statements that return no rows. 1 on success.
int cra_sqlite_exec(CraSQLite *db, const char *sql);
/// NULL when the SQL doesn't compile.
CraSQLiteStatement *cra_sqlite_prepare(CraSQLite *db, const char *sql);
/// 1 for a row, 0 when done, -1 on an error.
int cra_sqlite_step(CraSQLiteStatement *statement);
void cra_sqlite_finalize(CraSQLiteStatement *statement);
int cra_sqlite_column_count(CraSQLiteStatement *statement);
const char *cra_sqlite_column_name(CraSQLiteStatement *statement, int column);
/// SQLite's type codes: 1 integer, 2 float, 3 text, 4 blob, 5 null.
int cra_sqlite_column_type(CraSQLiteStatement *statement, int column);
int64_t cra_sqlite_column_int64(CraSQLiteStatement *statement, int column);
double cra_sqlite_column_double(CraSQLiteStatement *statement, int column);
const char *cra_sqlite_column_text(CraSQLiteStatement *statement, int column);
const void *cra_sqlite_column_blob(CraSQLiteStatement *statement, int column);
int cra_sqlite_column_bytes(CraSQLiteStatement *statement, int column);
/// Parameters count from 1; text and blobs are copied. 1 on success.
int cra_sqlite_bind_int64(CraSQLiteStatement *statement, int index, int64_t value);
int cra_sqlite_bind_double(CraSQLiteStatement *statement, int index, double value);
int cra_sqlite_bind_text(CraSQLiteStatement *statement, int index, const char *value);
int cra_sqlite_bind_blob(CraSQLiteStatement *statement, int index, const void *value, int length);
int cra_sqlite_bind_null(CraSQLiteStatement *statement, int index);

// MARK: - Browser callbacks

typedef enum CraDownloadState {
    CraDownloadStateInProgress = 0,
    CraDownloadStateComplete = 1,
    CraDownloadStateCancelled = 2,
    CraDownloadStateInterrupted = 3,
} CraDownloadState;

typedef struct CraDownloadInfo {
    uint32_t identifier;
    const char *url;
    const char *full_path;
    const char *suggested_name;
    int64_t received_bytes;
    int64_t total_bytes;
    int percent;
    CraDownloadState state;
    /// Paused from its row's menu (still in progress for Chromium).
    int paused;
} CraDownloadInfo;

/// What a download row's menu asks of one in progress (CraCEF.h's CraDownloadControl).
typedef enum CraDownloadControl {
    CraDownloadControlPause = 0,
    CraDownloadControlResume = 1,
    CraDownloadControlCancel = 2,
} CraDownloadControl;

/// Pauses, resumes or cancels download `identifier`; its next report shows the change. 0 when no
/// download in progress has that id. UI thread.
int cra_cef_control_download(uint32_t identifier, CraDownloadControl action);

/// Modifier bits of CraKeyEvent, the same values as CEF's cef_event_flags_t.
enum {
    CraKeyModifierShift = 1 << 1,
    CraKeyModifierControl = 1 << 2,
    CraKeyModifierAlt = 1 << 3,
};

/// A key press (raw key down) on a page.
typedef struct CraKeyEvent {
    /// The Windows virtual-key code (VK_*; 'A'..'Z' and '0'..'9' are their ASCII values).
    int key_code;
    uint32_t modifiers;
    /// Repeated by holding the key down.
    int is_repeat;
} CraKeyEvent;

/// Permission kinds, a bitmask as on macOS (CraCEF.h): from 1 << 5 up, Chrome's other request
/// types in CraCore's PermissionPrompt.requests order (clipboard, window management, local
/// network...), so the prompt can say what a page asks for. A type CEF adds later comes as 16.
enum {
    CraPermissionCamera = 1,
    CraPermissionMicrophone = 2,
    CraPermissionLocation = 4,
    CraPermissionNotifications = 8,
    CraPermissionOther = 16,
};

/// The page's connection (CefSSLStatus), for the site control center's Secure badge.
typedef struct CraSSLStatus {
    /// The page came over a connection with a certificate (https, whatever its errors).
    int secure_connection;
    /// net::CertStatus bits.
    uint32_t cert_status;
    /// net::SSLStatus::ContentStatus bits: http content the page showed or ran.
    uint32_t content_status;
    /// The server sent a certificate (cra_browser_show_certificate has something to show).
    int has_certificate;
} CraSSLStatus;

/// A DevTools protocol answer: `success` and the result (or the error) as JSON, `length` bytes.
typedef void (*CraDevToolsResult)(void *context, int success, const char *json, size_t length);

/// A rectangle in DIPs.
typedef struct CraRectD {
    double x, y, width, height;
} CraRectD;

/// Every member may be NULL. `context` is passed back to each.
typedef struct CraBrowserCallbacks {
    void *context;
    void (*title_changed)(void *context, const char *title);
    void (*address_changed)(void *context, const char *url);
    void (*loading_changed)(void *context, int loading, int can_go_back, int can_go_forward);
    void (*renderer_terminated)(void *context, int code);
    void (*progress_changed)(void *context, double progress);
    void (*load_finished)(void *context, const char *url, int status_code);
    /// The page's favicon as PNG bytes (up to 64 px, at 2x when the site has it).
    void (*favicon_loaded)(void *context, const char *icon_url, const uint8_t *png, size_t length);
    void (*status_message_changed)(void *context, const char *message);
    /// The page's theme colour as "#RRGGBB", "none", or "" when unknown.
    void (*theme_color_reported)(void *context, const char *hex);
    /// The colour the page paints behind its content as "#RRGGBB"; "" when a new page starts.
    void (*background_color_reported)(void *context, const char *hex);
    void (*fullscreen_changed)(void *context, int fullscreen);
    /// Ctrl-click, middle-click and similar: open a plain new tab.
    void (*new_tab_requested)(void *context, const char *url, int background);
    /// View Page/Frame Source: the raw page address. Swift's shared ViewSource policy opens
    /// its view-source: address in a Cra tab instead of handing a temporary file to Windows.
    void (*view_source_requested)(void *context, const char *url);
    /// A link the user clicked that may open in a Peek instead (Arc): one the page navigates to
    /// (`new_tab` and `shift_click` 0), a target=_blank one (`new_tab` 1), a Shift-click
    /// (`shift_click` 1). Return nonzero when Cra opened it; the page then doesn't.
    int (*opens_peek)(void *context, const char *url, int shift_click, int new_tab);
    /// window.open / target=_blank: return a popup host (a browser made with a NULL url) so
    /// the popup keeps its opener, or NULL to block it.
    CraBrowser *(*popup_host_requested)(void *context, const char *url, int background);
    /// Reserved shortcuts, before the page sees the key. Return nonzero to consume it.
    int (*key_event)(void *context, const CraKeyEvent *event);
    /// Keys the page did not handle. Return nonzero to consume it.
    int (*unhandled_key_event)(void *context, const CraKeyEvent *event);
    void (*download_updated)(void *context, const CraDownloadInfo *download);
    /// Ask the user, then answer with cra_browser_answer_permission(request_id).
    void (*permission_requested)(void *context, uint64_t request_id, const char *origin, uint32_t kinds);
    /// Find in page: `count` matches, `active_match` (1-based) is highlighted; -1 when unchanged.
    void (*find_result)(void *context, int count, int active_match);
    void (*media_capture_changed)(void *context, int capturing);
    /// The page took the keyboard, or the mouse was pressed in it (a click into a page Chromium
    /// already counts as focused reports nothing else).
    void (*focus_received)(void *context);
    /// The page's DevTools opened: from cra_browser_show_dev_tools, or from Chromium itself (the
    /// page's Inspect menu item, F12 in the frontend). They open docked in the page's place, where
    /// Chrome's frontend lays the page out beside them, or in a window of their own once the user
    /// undocked them; moving between the two is not reported.
    void (*dev_tools_opened)(void *context);
    /// They closed (their own close button, cra_browser_close_dev_tools, or the window's).
    void (*dev_tools_closed)(void *context);
    /// The frontend shows `panel` ("elements", "console", "network", ...): when it loads, and when
    /// the user or cra_browser_set_dev_tools_action switches.
    void (*dev_tools_panel)(void *context, const char *panel);
    /// A key press while DevTools have the keyboard. Return nonzero to consume it.
    int (*dev_tools_key_event)(void *context, const CraKeyEvent *event);
    /// Chromium is done with the page; the CraBrowser is freed after this returns.
    void (*closed)(void *context);
    /// The main frame committed (CEF's OnLoadStart; the Mac's didChangeCommittedLoad), or, with 0,
    /// a new navigation started and waits for its answer: at each one, also while the last still waits.
    void (*committed_load_changed)(void *context, int committed);
    void (*apply_page_rules)(void *context, const char *url);
    /// The link menu's extra items for this page, asked as the menu opens: bits of CraCore's
    /// LinkMenuExtra (1 Open Link in Split View, 2 Open Link in Little Window), under Open Link
    /// in New Window.
    int (*link_menu_items)(void *context);
    /// One of them was picked (`item`: its bit) for the link at `url`.
    void (*link_menu_chosen)(void *context, const char *url, int item);
    /// Chromium downloads an Alt-clicked link; Arc opens it in Split View (#298). Asked before the
    /// download starts, with the keys held at the page's last left press (`keys`: 1 Shift, 2 Ctrl,
    /// 4 Alt) and how long ago it was in seconds (-1 when the last press was in another page).
    /// Return nonzero when Cra opened the link instead; the download then doesn't start.
    int (*download_opens_split)(void *context, const char *url, int keys, double click_age);
    /// Docked DevTools left the page `room` (DIPs from the top left of the page's place, which is
    /// `frontend_width` × `frontend_height`): Arc's handle between them (#1762) takes its share.
    /// Fill `page` and `handle` the same way and return the side DevTools are on (1 right, 2 left,
    /// 3 bottom, 4 top), or 0 for no handle (the page keeps all of `room`).
    int (*dev_tools_handle_split)(void *context, const CraRectD *room, double frontend_width, double frontend_height,
                                  CraRectD *page, CraRectD *handle);
    /// The handle is dragged: `phase` 0 pressed, 1 moved, 2 let go; `dx`, `dy` DIPs from the press,
    /// y growing down.
    void (*dev_tools_handle_drag)(void *context, int phase, double dx, double dy);
} CraBrowserCallbacks;

// MARK: - Browser

/// A page as a child window of `parent` (an HWND) at `x, y, width, height` (physical pixels,
/// relative to the parent's client area). A NULL `url` makes a popup host that adopts the
/// popup returned for it from popup_host_requested.
CraBrowser *cra_browser_create(uintptr_t parent, int x, int y, int width, int height, const char *url,
                               CraBrowserCallbacks callbacks);
/// The same, in the off-the-record profile private windows share when `incognito` is non-zero,
/// else in the profile whose folder is `profile_path` (under the cache root; NULL or empty is
/// Default).
CraBrowser *cra_browser_create_in(uintptr_t parent, int x, int y, int width, int height, const char *url,
                                  int incognito, const char *profile_path, CraBrowserCallbacks callbacks);
/// The same, made hidden: Chromium's window starts without WS_VISIBLE (a spare page made ahead,
/// which cra_browser_set_visible shows once a tab takes it).
CraBrowser *cra_browser_create_hidden_in(uintptr_t parent, int x, int y, int width, int height, const char *url,
                                         int incognito, const char *profile_path, CraBrowserCallbacks callbacks);
/// The same, visible, with JavaScript of its own that each new main-frame context runs before the
/// page's scripts, after cra_cef_set_document_start_script's (an extension popup's chrome.tabs
/// shim, CraCore ExtensionPopupTabs). NULL or "" for none.
CraBrowser *cra_browser_create_with_start_script(uintptr_t parent, int x, int y, int width, int height,
                                                 const char *url, int incognito, const char *profile_path,
                                                 const char *start_script, CraBrowserCallbacks callbacks);
void cra_browser_set_frame(CraBrowser *browser, int x, int y, int width, int height);
/// Moves the page (and its docked DevTools) into another window, live: a Little Window's page
/// going into a browser window. Set its frame for the new parent after.
void cra_browser_set_parent(CraBrowser *browser, uintptr_t parent);
/// Shows or hides the page (a background tab is hidden; Chromium also throttles it).
void cra_browser_set_visible(CraBrowser *browser, int visible);
/// Lays a picture of the page, as it is on screen now, over it until cra_browser_uncover: 1 when one
/// is up (the first stays when asked again), 0 when the page isn't on screen or can't be read and
/// `fallback` (0xRRGGBB) is -1. The mouse goes through it. A new size or place, hiding the page and
/// closing it take it away too.
int cra_browser_cover(CraBrowser *browser, int fallback);
void cra_browser_uncover(CraBrowser *browser);
/// The page's place shows `rgb` (0xRRGGBB), from before Chromium has made its window until this is called with -1: a
/// new page's window is white until the page draws. It follows the page's place and hides with it, and the mouse goes
/// through it. A crashed renderer and closing the page end it too.
void cra_browser_set_canvas(CraBrowser *browser, int rgb);
void cra_browser_set_focused(CraBrowser *browser, int focused);

void cra_browser_load_url(CraBrowser *browser, const char *url);
void cra_browser_go_back(CraBrowser *browser);
void cra_browser_go_forward(CraBrowser *browser);
void cra_browser_reload(CraBrowser *browser);
void cra_browser_reload_ignoring_cache(CraBrowser *browser);
void cra_browser_stop_loading(CraBrowser *browser);
void cra_browser_exit_fullscreen(CraBrowser *browser);

int cra_browser_is_created(CraBrowser *browser);
int cra_browser_is_loading(CraBrowser *browser);
/// The main frame's current navigation has its answer (committed); 0 while it waits for one.
int cra_browser_has_committed_load(CraBrowser *browser);
/// The page's last left or middle press, as long as it is the last press in any page: its age in
/// seconds (-1 for none) and its keys in `keys` (1 Shift, 2 Ctrl, 4 Alt, 8 the middle button). A
/// tab, window or download Chromium asks for a moment after a click reads what the click meant (#1771).
double cra_browser_last_click(CraBrowser *browser, int *keys);
/// The click is used up: the next request reads none.
void cra_browser_take_click(CraBrowser *browser);
/// The main-frame navigations the page has started, redirects not counted.
int cra_browser_navigation_starts(CraBrowser *browser);
/// Seconds since the last of them started, -1 before the first.
double cra_browser_navigation_age(CraBrowser *browser);
/// The address the main frame is navigating to (or last navigated to), redirects followed;
/// UTF-8, valid until the next call into this browser.
const char *cra_browser_navigating_url(CraBrowser *browser);
int cra_browser_can_go_back(CraBrowser *browser);
int cra_browser_can_go_forward(CraBrowser *browser);
/// Whether the page has shown a document: 0 while its only navigation became a download.
int cra_browser_has_document(CraBrowser *browser);
/// UTF-8, valid until the next call into this browser.
const char *cra_browser_current_url(CraBrowser *browser);
const char *cra_browser_current_title(CraBrowser *browser);
/// The page closed itself (window.close()) rather than through cra_browser_close. Known once it has closed: ask in
/// the `closed` callback, after which `browser` is gone.
int cra_browser_closed_by_page(CraBrowser *browser);

double cra_browser_zoom_level(CraBrowser *browser);
void cra_browser_set_zoom_level(CraBrowser *browser, double level);
void cra_browser_find(CraBrowser *browser, const char *text, int forward, int match_case, int find_next);
void cra_browser_stop_finding(CraBrowser *browser, int clear_selection);
/// Mutes or unmutes the page. The bridge keeps it: a page muted before Chromium made it starts muted,
/// and it stays muted on its next page.
void cra_browser_set_audio_muted(CraBrowser *browser, int muted);
void cra_browser_answer_permission(CraBrowser *browser, uint64_t request_id, int allowed);
void cra_browser_execute_javascript(CraBrowser *browser, const char *script);
/// Runs `script` in every frame of the page but its main one (frames from other sites included).
void cra_browser_execute_javascript_in_subframes(CraBrowser *browser, const char *script);
/// Opens the page's DevTools, or brings them forward when open (then the pending action runs).
void cra_browser_show_dev_tools(CraBrowser *browser);
void cra_browser_close_dev_tools(CraBrowser *browser);
/// 1 while the page's DevTools are open.
int cra_browser_has_dev_tools(CraBrowser *browser);
/// What the frontend does once it is up, as Chrome's DevToolsToggleAction: "console", "network"
/// or "elements" shows that panel, "inspect" starts the element picker. It runs when the frontend
/// next loads (cra_browser_show_dev_tools) or on cra_browser_apply_dev_tools_action, then clears.
/// NULL clears it.
void cra_browser_set_dev_tools_action(CraBrowser *browser, const char *action);
/// Runs the pending action in DevTools already open, without bringing them forward.
void cra_browser_apply_dev_tools_action(CraBrowser *browser);
/// Runs `script` in the page's DevTools frontend while they are open.
void cra_browser_execute_javascript_in_dev_tools(CraBrowser *browser, const char *script);
/// The look of the handle beside docked DevTools (#1762): `count` grey stops across it from the
/// page's side (location 0) to DevTools' (1), each a white level from 0 to 1, and its dot, centred:
/// its diameter in DIPs, and the white level and alpha it lays over the fill.
void cra_browser_set_dev_tools_handle_look(CraBrowser *browser, const double *locations, const double *whites, int count,
                                           double dot_diameter, double dot_white, double dot_alpha);
void cra_browser_print(CraBrowser *browser);
/// Asks view_source_requested for this page's URL; it never opens a temporary file in Windows.
void cra_browser_view_source(CraBrowser *browser);
/// Runs one of Chrome's own commands by its IDC_ name ("IDC_TASK_MANAGER", "IDC_ROUTE_MEDIA") on this
/// page, as the Mac's runChromeCommand: 1 when Chrome ran it, 0 when this Chromium lacks it or can't now.
int cra_browser_run_chrome_command(CraBrowser *browser, const char *name);
/// Runs a DevTools protocol method ("Page.captureScreenshot") with `params` (a JSON object, NULL
/// for none). `done` is called exactly once, on the main thread: with the answer, or with
/// success 0 when the page closes first or the message could not be sent.
void cra_browser_send_dev_tools_method(CraBrowser *browser, const char *method, const char *params, void *context,
                                       CraDevToolsResult done);
/// The connection of the page on screen; 0 before anything has committed.
int cra_browser_ssl_status(CraBrowser *browser, CraSSLStatus *out);
/// Windows' certificate dialog for the page's certificate and its issuers, owned by `owner` (an
/// HWND). Modal: returns once it is closed. 0 when the page has no certificate.
int cra_browser_show_certificate(CraBrowser *browser, uintptr_t owner);

/// The answer to cra_fetch_url: the HTTP status (0 when no answer came) and the body.
typedef void (*CraFetchResult)(void *context, int status, const char *body, size_t length);
/// GETs `url` with the cookies of the profile at `profile_path` (NULL or "" for Default), as the
/// Mac's CraCEFRuntime.fetchURL does for Gmail's preview. `done` is called exactly once, on the
/// main thread.
void cra_fetch_url(const char *url, const char *profile_path, void *context, CraFetchResult done);

/// The answer to cra_session_fetch: the HTTP status (0 when no answer came), the address that
/// answered, its Location for a 3xx (NULL otherwise) and the body.
typedef void (*CraSessionFetchResult)(void *context, int status, const char *url, const char *location,
                                      const char *body, size_t length);
/// A live folder plugin's session request (the Mac's CraCEFRuntime.fetchPluginURL): GETs `url` with
/// the cookies of the profile at `profile_path` and `headers` ("Name: value" lines), and stops at a
/// redirect, whose next address the caller checks before following it. `done` is called exactly
/// once, on the main thread.
void cra_session_fetch(const char *url, const char *headers, const char *profile_path, void *context,
                       CraSessionFetchResult done);

/// A live folder plugin call's host process (CraPluginHost.cpp): CraPluginHost.exe at `exe_path`,
/// started in an AppContainer with no capabilities and a job that allows it no other process, its
/// stdin and stdout piped to Cra. NULL when it could not start, with the reason in `error`. Any thread.
typedef struct CraPluginHost CraPluginHost;
CraPluginHost *cra_plugin_host_start(const char *exe_path, char *error, size_t error_size);
/// Writes all of `data` to the host's stdin; 0 when the pipe is gone.
int cra_plugin_host_write(CraPluginHost *host, const char *data, size_t length);
/// Blocks for the host's next line, handed out without its line end in `*line` (free it with
/// cra_plugin_host_free_line): its length, -1 once the host has ended, -2 past `max` bytes.
long long cra_plugin_host_read_line(CraPluginHost *host, char **line, size_t max);
void cra_plugin_host_free_line(char *line);
/// The host's exit code once it has ended (waits up to 2 s), STILL_ACTIVE (259) while it runs: the reason a
/// plug-in stopped (0xC0000135 a DLL the sandbox can't load, 0xC0000022 access denied).
unsigned long cra_plugin_host_exit_code(CraPluginHost *host);
/// Ends the host at once (the watchdog), from any thread: a read waiting on it returns -1.
void cra_plugin_host_kill(CraPluginHost *host);
/// Ends the host if it still runs and frees everything; after the last read and write.
void cra_plugin_host_close(CraPluginHost *host);

/// Asynchronous: `closed` fires once Chromium is done, and is the only callback that still
/// fires after this call. The browser must not be used once `closed` has fired.
void cra_browser_close(CraBrowser *browser);

#ifdef __cplusplus
}
#endif
