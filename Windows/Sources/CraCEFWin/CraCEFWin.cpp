// CEF on Windows behind the C surface in include/CraCEFWin.h: the counterpart of
// Sources/CraCEF/CraCEF.mm, with HWNDs in place of NSViews.
//
// Threading: CEF's UI thread is the app's main thread. Chromium asks for work through
// OnScheduleMessagePumpWork (from any thread); a message-only window on the main thread turns
// that into CefDoMessageLoopWork calls from WinUI's own message loop. This is cefclient's
// MainMessageLoopExternalPumpWin, and it keeps every callback on the main thread as on macOS.
#include "CraCEFWin.h"
#include "CraPageCover.h"

#include <windows.h>
#include <shlobj.h>
#include <wincrypt.h>

#include <atomic>
#include <climits>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <map>
#include <set>
#include <string>
#include <unordered_map>
#include <algorithm>
#include <fstream>
#include <iterator>
#include <mutex>
#include <thread>
#include <vector>

// The Mac's ad and tracker matcher, plain C++ with no CEF or Cocoa: the same domain list and
// the same third-party rule on both platforms.
#include "../../../Sources/CraEngine/CraContentBlocker.h"

// libcef_dll_wrapper is built with MSVC, where CEF's TRIVIAL_ABI is empty. This file is built
// with clang, where the same headers would mark CefRefPtr [[clang::trivial_abi]] and pass it in
// a register instead of by address: CefExecuteProcess then read its CefApp argument from address
// 0. Empty it here, before any other CEF header, so both sides pass CefRefPtr the same way.
#include "include/base/cef_compiler_specific.h"
#undef TRIVIAL_ABI
#define TRIVIAL_ABI

#include "include/cef_app.h"
#include "include/cef_browser.h"
#include "include/cef_client.h"
#include "include/cef_command_handler.h"
#include "include/cef_devtools_message_observer.h"
#include "include/cef_id_mappers.h"
#include "include/cef_parser.h"
#include "include/cef_request_context.h"
#include "include/cef_task.h"
#include "include/cef_urlrequest.h"
#include "include/cef_v8.h"
#include "include/cef_values.h"
#include "include/cef_version.h"
#include "include/views/cef_browser_view.h"
#include "include/wrapper/cef_helpers.h"

#if __has_builtin(__is_trivially_relocatable)
static_assert(!__is_trivially_relocatable(CefRefPtr<CefApp>),
              "CefRefPtr must be passed by address, as the MSVC-built wrapper expects");
#endif

namespace {

std::wstring Wide(const char *utf8) {
    if (!utf8 || !*utf8) return std::wstring();
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    std::wstring out(n > 0 ? n - 1 : 0, L'\0');
    if (n > 1) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), n);
    return out;
}

/// Chromium canonicalizes its user_data_dir with _wfullpath, but CEF compares a request
/// context's cache path literally against it. Foundation URLs use forward slashes: without
/// the same spelling here, a named profile silently becomes off-the-record and loses storage
/// on restart. Keep the root and every named profile on that same Windows path spelling.
std::wstring CachePath(const char *utf8) {
    std::wstring path = Wide(utf8);
    if (path.empty()) return path;
    wchar_t *absolute = _wfullpath(nullptr, path.c_str(), MAX_PATH);
    if (!absolute) return path;
    path = absolute;
    std::free(absolute);
    return path;
}

/// "rgb(r, g, b)" or "rgba(r, g, b, a)" as "#RRGGBB"; "" for a transparent or unknown colour.
std::string HexFromCSSColor(const std::string &css) {
    int r = 0, g = 0, b = 0;
    float a = 1;
    if (sscanf(css.c_str(), "rgba(%d, %d, %d, %f)", &r, &g, &b, &a) == 4 ||
        sscanf(css.c_str(), "rgb(%d, %d, %d)", &r, &g, &b) == 3) {
        if (a > 0.5f) {
            char hex[8];
            snprintf(hex, sizeof hex, "#%02X%02X%02X", r & 0xFF, g & 0xFF, b & 0xFF);
            return hex;
        }
    }
    return std::string();
}

// The page probes from Sources/CraCEF/CraCEF.mm; their answers come back as console messages.
#define CRA_PAGE_BACKGROUND_FN                                                                                  \
    "function(){var r=document.documentElement;if(!r)return '';"                                                \
    "var bg=function(e){var c=e?getComputedStyle(e).backgroundColor:'';return "                                 \
    "c&&c!=='transparent'&&c!=='rgba(0, 0, 0, 0)'?c:'';};"                                                      \
    "var c=bg(r)||bg(document.body);"                                                                           \
    "if(!c){var d=document.createElement('div');d.style.color='Canvas';r.appendChild(d);c=getComputedStyle(d)." \
    "color;d.remove();}"                                                                                        \
    "return c;}"

// The probes report through window.__craReport(kind, value), a native function the renderer
// (CraRendererApp) puts in each main frame: its calls reach the page's client as a "Cra.report"
// process message and never show in DevTools. Without it (a renderer that isn't Cra's helper)
// they fall back to console.debug, which OnConsoleMessage reads.
#define CRA_REPORT "(window.__craReport||function(k,v){console.debug('__cra_'+k+':'+v);})"
const char kBackgroundProbe[] =
    "(function(){if(!window.__craBg){var color=" CRA_PAGE_BACKGROUND_FN ";"
    "window.__craBg=function(){try{var c=color();if(c)" CRA_REPORT "('bg',c);}catch(e){}};"
    "matchMedia('(prefers-color-scheme: dark)').addEventListener('change',function(){setTimeout(window.__craBg,50);});"
    "setTimeout(window.__craBg,1500);}"
    "window.__craBg();})();";

const char kThemeProbe[] =
    "(function(){function probe(){try{var c='';var ms=document.querySelectorAll('meta[name=\"theme-color\"]');"
    "for(var i=0;i<ms.length;i++){if(!ms[i].getAttribute('media')){c=ms[i].getAttribute('content')||'';if(c)break;}}"
    "if(!c&&document.body){var b=getComputedStyle(document.body).backgroundColor;if(b&&b!=='rgba(0, 0, 0, "
    "0)'&&b!=='transparent'){c=b;}}"
    "if(!c){var h=getComputedStyle(document.documentElement).backgroundColor;if(h&&h!=='rgba(0, 0, 0, "
    "0)'&&h!=='transparent'){c=h;}}"
    "if(!c){c='rgb(255, 255, 255)';}"
    "var d=document.createElement('div');d.style.color=c;document.body.appendChild(d);"
    "var rgb=getComputedStyle(d).color;d.remove();" CRA_REPORT "('theme',rgb);}catch(e){}}"
    "probe();setTimeout(probe,1500);})();";

/// Settings for every page Cra makes. Cra draws its own status bubble.
void CraPageSettings(CefBrowserSettings &settings) {
    settings.chrome_status_bubble = STATE_DISABLED;
    // A page with no background of its own is white, as in Chrome and on the Mac. Chrome-style browsers otherwise
    // take the dark theme's web-contents grey (#1F1F1F) under black text while Windows is dark (PC tests, 12 Nov
    // and 13 Dec 2026: info.cern.ch, a bare file:// page). CefSettings.background_color alone didn't reach them.
    settings.background_color = CefColorSetARGB(255, 255, 255, 255);
}

/// Cra shows downloads itself, the way Arc does. Chrome's download bubble ("10Mb.dat · Done")
/// still pops up at the page's top left when a download finishes: Chrome's "Show downloads
/// when they're done" setting, off as on the Mac (HideDownloadBubble in CraCEF.mm).
void HideDownloadBubble(CefRefPtr<CefRequestContext> context) {
    if (!context) return;
    CefRefPtr<CefValue> off = CefValue::Create();
    off->SetBool(false);
    CefString error;
    if (!context->SetPreference("download_bubble.partial_view_enabled", off, error)) {
        fprintf(stderr, "CraCEFWin: download_bubble.partial_view_enabled: %s\n", error.ToString().c_str());
    }
}

/// Whether the only page behind the current one is the about:blank a page starts on when it is made ahead (a spare,
/// SparePagesWin) and then given its address: Back went to that blank page (#152, PC test 18 Dec 2026).
struct BlankStart : public CefNavigationEntryVisitor {
    bool blank_first = false;
    int current = -1;
    bool Visit(CefRefPtr<CefNavigationEntry> entry, bool is_current, int index, int) override {
        if (index == 0) {
            std::string url = entry->GetURL().ToString();
            blank_first = url.empty() || url == "about:blank";
        }
        if (is_current) current = index;
        return true;
    }
    IMPLEMENT_REFCOUNTING(BlankStart);
};

bool OnlyBlankBehind(CefRefPtr<CefBrowser> browser) {
    if (!browser) return false;
    CefRefPtr<BlankStart> visitor = new BlankStart;
    browser->GetHost()->GetNavigationEntries(visitor, false);
    return visitor->blank_first && visitor->current == 1;
}

/// A page with no background of its own is white, as in Chrome and on the Mac. `background_color` (CraPageSettings)
/// reached only the pages made hidden ahead (spares). A page made where it shows draws no ground at all (its own pixels
/// are transparent where nothing is painted, so the inspector's default-background override does nothing), and the view
/// Chrome hosts it in shows through: the dark theme's web-contents grey (#1F1F1F) under black text, about:blank and a
/// showModal dialog's ground too (PC tests 13, 18 and 19 Dec 2026). That view, the page's BrowserView, is made white.
/// CEF resets it when the theme changes, so it is set again at each page start.
void DefaultWhiteBackground(CefRefPtr<CefBrowser> browser) {
    if (!browser || !CefCurrentlyOn(TID_UI)) return;
    if (CefRefPtr<CefBrowserView> view = CefBrowserView::GetForBrowser(browser))
        view->SetBackgroundColor(CefColorSetARGB(255, 255, 255, 255));
    else if (static bool told = false; !told) {
        told = true;
        fprintf(stderr, "CraCEFWin: a page has no BrowserView to make white\n");
    }
}

/// Chrome's "Always use secure connections" (Settings ▸ Privacy, `httpsOnly`), on every profile.
bool g_httpsOnly = false;

void ApplyHttpsOnly(CefRefPtr<CefRequestContext> context) {
    if (!context) return;
    CefRefPtr<CefValue> value = CefValue::Create();
    value->SetBool(g_httpsOnly);
    CefString error;
    if (!context->SetPreference("https_only_mode_enabled", value, error)) {
        fprintf(stderr, "CraCEFWin: https_only_mode_enabled: %s\n", error.ToString().c_str());
    }
}

/// View ▸ Appearance, what websites see (`WebsiteAppearance.chromiumMode`): 0 follows Windows,
/// 1 light, 2 dark. The Mac's ApplyWebsiteAppearance.
int g_websiteAppearance = 0;

void ApplyWebsiteAppearance(CefRefPtr<CefRequestContext> context) {
    if (!context) return;
    cef_color_variant_t mode = g_websiteAppearance == 1 ? CEF_COLOR_VARIANT_LIGHT
        : g_websiteAppearance == 2 ? CEF_COLOR_VARIANT_DARK : CEF_COLOR_VARIANT_SYSTEM;
    if (context->GetChromeColorSchemeMode() != mode) context->SetChromeColorScheme(mode, 0);
}

/// Settings ▸ Tabs ▸ Dark websites (DarkWebsites.pref), on every profile. Chromium repaints open
/// pages when it changes. The Mac's DarkWebsitesSetting.
bool g_forceDark = false;

void ApplyForceDark(CefRefPtr<CefRequestContext> context) {
    if (!context) return;
    CefRefPtr<CefValue> current = context->GetPreference("webkit.webprefs.force_dark_mode_enabled");
    if (current && current->GetType() == VTYPE_BOOL && current->GetBool() == g_forceDark) return;
    if (!current && !g_forceDark) return;
    CefRefPtr<CefValue> value = CefValue::Create();
    value->SetBool(g_forceDark);
    CefString error;
    if (!context->SetPreference("webkit.webprefs.force_dark_mode_enabled", value, error)) {
        fprintf(stderr, "CraCEFWin: webkit.webprefs.force_dark_mode_enabled: %s\n", error.ToString().c_str());
    }
}

/// A page's second download (and its third…) goes ahead. Chrome holds downloads after the first
/// one from a page until the user answers "download multiple files?", but a Cra page has no
/// Chrome permission manager to ask with, so Chromium's DownloadRequestLimiter cancelled every
/// later one silently: after one download, a page's other download links did nothing (PC test,
/// 22 Nov 2026). Allowing them by default is what Chrome does once that question is answered.
void AllowMultipleDownloads(CefRefPtr<CefRequestContext> context) {
    if (!context) return;
    // Both URLs empty: the profile's default, which a site's own setting still overrides.
    context->SetContentSetting(CefString(), CefString(), CEF_CONTENT_SETTING_TYPE_AUTOMATIC_DOWNLOADS,
                               CEF_CONTENT_SETTING_VALUE_ALLOW);
}

/// What every profile gets once it loads (ApplyProfilePreferences in CraCEF.mm).
void ApplyProfilePreferences(CefRefPtr<CefRequestContext> context) {
    HideDownloadBubble(context);
    AllowMultipleDownloads(context);
    ApplyHttpsOnly(context);
    ApplyWebsiteAppearance(context);
    ApplyForceDark(context);
}

/// Set once Cra starts quitting: no more extension calls into Swift.
bool g_quitting = false;

// Cra's extension list (ExtensionList.swift) reads extensions.settings live. On disk it lags
// ~10 s behind an install (Chromium batches its pref writes), so a just-installed extension
// would be missing from the Site Control Center (the Mac's #43); the live pref is not.
void *g_extensionsChangedContext = nullptr;
CraExtensionsChangedHandler g_extensionsChangedHandler = nullptr;
bool g_extensionsChangePending = false;

class NotifyExtensionsChanged : public CefTask {
public:
    void Execute() override {
        g_extensionsChangePending = false;
        if (g_extensionsChangedHandler && !g_quitting) g_extensionsChangedHandler(g_extensionsChangedContext);
    }
private:
    IMPLEMENT_REFCOUNTING(NotifyExtensionsChanged);
};

class ExtensionSettingsObserver : public CefPreferenceObserver {
public:
    void OnPreferenceChanged(const CefString &name) override {
        // An install changes the pref several times in a row: one reload for all of them.
        if (!g_extensionsChangedHandler || g_extensionsChangePending || g_quitting) return;
        g_extensionsChangePending = true;
        CefPostTask(TID_UI, new NotifyExtensionsChanged());
    }
private:
    IMPLEMENT_REFCOUNTING(ExtensionSettingsObserver);
};

std::vector<CefRefPtr<CefRegistration>> g_extensionSettingsObservers;

void ObserveExtensionSettings(CefRefPtr<CefRequestContext> context) {
    static CefRefPtr<ExtensionSettingsObserver> observer = new ExtensionSettingsObserver();
    if (!context) return;
    if (CefRefPtr<CefRegistration> r = context->AddPreferenceObserver("extensions.settings", observer)) {
        g_extensionSettingsObservers.push_back(r);
    }
}

/// Named profiles whose request context has loaded: their preferences can be read.
std::set<std::wstring> g_readyProfiles;

/// The off-the-record profile private windows share (an empty cache path keeps cookies,
/// storage and cache in memory), until the last of them closes (cra_cef_end_incognito_session).
/// Its preferences get Cra's settings once it loads, as the Mac's IncognitoContext does.
CefRefPtr<CefRequestContext> g_incognitoContext;
bool g_incognitoReady = false;  // its preferences can be set

class IncognitoContextHandler : public CefRequestContextHandler {
public:
    void OnRequestContextInitialized(CefRefPtr<CefRequestContext> context) override {
        ApplyProfilePreferences(context);
        if (g_incognitoContext && context->IsSame(g_incognitoContext)) g_incognitoReady = true;
    }
private:
    IMPLEMENT_REFCOUNTING(IncognitoContextHandler);
};

CefRefPtr<CefRequestContext> IncognitoContext() {
    if (!g_incognitoContext) {
        g_incognitoReady = false;
        g_incognitoContext = CefRequestContext::CreateContext(CefRequestContextSettings(), new IncognitoContextHandler());
    }
    return g_incognitoContext;
}

/// Arc's Profiles: a space's own cookies, logins, storage and cache in a folder next to Default
/// (it must sit under root_cache_path), one request context per folder so spaces on the same
/// profile share their sign-ins (ProfileContext in CraCEF.mm). An empty path is the global
/// Default profile. CreateBrowser waits for a context still loading from disk.
class ProfileContextHandler : public CefRequestContextHandler {
public:
    explicit ProfileContextHandler(std::wstring path) : path_(std::move(path)) {}
    void OnRequestContextInitialized(CefRefPtr<CefRequestContext> context) override {
        ApplyProfilePreferences(context);
        ObserveExtensionSettings(context);
        g_readyProfiles.insert(path_);
    }
private:
    std::wstring path_;
    IMPLEMENT_REFCOUNTING(ProfileContextHandler);
};

std::unordered_map<std::wstring, CefRefPtr<CefRequestContext>> g_profileContexts;

CefRefPtr<CefRequestContext> ProfileContext(const std::wstring &path) {
    if (path.empty()) return nullptr;
    auto it = g_profileContexts.find(path);
    if (it != g_profileContexts.end()) return it->second;
    CefRequestContextSettings settings;
    CefString(&settings.cache_path) = path;
    settings.persist_session_cookies = true;
    CefRefPtr<CefRequestContext> context = CefRequestContext::CreateContext(settings, new ProfileContextHandler(path));
    g_profileContexts[path] = context;
    return context;
}

std::wstring DownloadsFolder() {
    PWSTR path = nullptr;
    std::wstring out;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Downloads, 0, nullptr, &path)) && path) out = path;
    if (path) CoTaskMemFree(path);
    return out;
}

/// Downloads in progress by id, for their rows' menus. UI thread only.
std::map<uint32_t, CefRefPtr<CefDownloadItemCallback>> g_downloadCallbacks;

/// Settings ▸ Profiles ▸ Download location (cra_cef_set_download_locations): Chromium folder ->
/// (folder, ask where to save). Set by Swift, read as downloads start.
std::mutex g_downloadLocationsLock;
std::map<std::string, std::pair<std::wstring, bool>> g_downloadLocations;

/// The folder a profile's download goes to: its chosen one while it's there, else Downloads.
std::wstring DownloadFolderFor(const std::string &profileFolder, bool *ask) {
    std::wstring folder;
    {
        std::lock_guard<std::mutex> lock(g_downloadLocationsLock);
        auto it = g_downloadLocations.find(profileFolder);
        if (it != g_downloadLocations.end()) {
            folder = it->second.first;
            *ask = it->second.second;
        }
    }
    while (folder.size() > 3 && (folder.back() == L'\\' || folder.back() == L'/')) folder.pop_back();
    if (!folder.empty()) {
        DWORD attributes = GetFileAttributesW(folder.c_str());
        if (attributes != INVALID_FILE_ATTRIBUTES && (attributes & FILE_ATTRIBUTE_DIRECTORY)) {
            if (folder.back() == L'\\' || folder.back() == L'/') folder.pop_back();  // "D:\\" -> "D:"
            return folder;
        }
    }
    return DownloadsFolder();
}

// Chrome's permission request types as the `kinds` bits (CraCEFWin.h), the table in
// Sources/CraCEF/CraCEF.mm, so the prompt can say what a page asks for.
const struct {
    uint32_t cef;
    uint32_t kind;
} kPermissionKinds[] = {
    {CEF_PERMISSION_TYPE_CAMERA_STREAM | CEF_PERMISSION_TYPE_CAMERA_PAN_TILT_ZOOM, CraPermissionCamera},
    {CEF_PERMISSION_TYPE_MIC_STREAM, CraPermissionMicrophone},
    {CEF_PERMISSION_TYPE_GEOLOCATION, CraPermissionLocation},
    {CEF_PERMISSION_TYPE_NOTIFICATIONS, CraPermissionNotifications},
    {CEF_PERMISSION_TYPE_CLIPBOARD, 1u << 5},
    {CEF_PERMISSION_TYPE_WINDOW_MANAGEMENT, 1u << 6},
    {CEF_PERMISSION_TYPE_LOCAL_NETWORK_ACCESS_DEPRECATED | CEF_PERMISSION_TYPE_LOCAL_NETWORK, 1u << 7},
    {CEF_PERMISSION_TYPE_LOOPBACK_NETWORK, 1u << 8},
    {CEF_PERMISSION_TYPE_STORAGE_ACCESS, 1u << 9},
    {CEF_PERMISSION_TYPE_TOP_LEVEL_STORAGE_ACCESS, 1u << 10},
    {CEF_PERMISSION_TYPE_LOCAL_FONTS, 1u << 11},
    {CEF_PERMISSION_TYPE_IDLE_DETECTION, 1u << 12},
    {CEF_PERMISSION_TYPE_MIDI_SYSEX, 1u << 13},
    {CEF_PERMISSION_TYPE_MULTIPLE_DOWNLOADS, 1u << 14},
    {CEF_PERMISSION_TYPE_KEYBOARD_LOCK, 1u << 15},
    {CEF_PERMISSION_TYPE_POINTER_LOCK, 1u << 16},
    {CEF_PERMISSION_TYPE_PROTECTED_MEDIA_IDENTIFIER, 1u << 17},
    {CEF_PERMISSION_TYPE_REGISTER_PROTOCOL_HANDLER, 1u << 18},
    {CEF_PERMISSION_TYPE_AR_SESSION, 1u << 19},
    {CEF_PERMISSION_TYPE_VR_SESSION, 1u << 20},
    {CEF_PERMISSION_TYPE_HAND_TRACKING, 1u << 21},
    {CEF_PERMISSION_TYPE_SENSORS, 1u << 22},
    {CEF_PERMISSION_TYPE_DISK_QUOTA, 1u << 23},
    {CEF_PERMISSION_TYPE_IDENTITY_PROVIDER, 1u << 24},
    {CEF_PERMISSION_TYPE_CAPTURED_SURFACE_CONTROL, 1u << 25},
    {CEF_PERMISSION_TYPE_WEB_APP_INSTALLATION, 1u << 26},
    {CEF_PERMISSION_TYPE_FILE_SYSTEM_ACCESS, 1u << 27},
    {CEF_PERMISSION_TYPE_AMBIENT_LOGIN, 1u << 28},
};

uint32_t PermissionKinds(uint32_t requested) {
    uint32_t kinds = 0;
    for (const auto &k : kPermissionKinds) {
        if (requested & k.cef) kinds |= k.kind;
        requested &= ~k.cef;
    }
    return requested ? kinds | CraPermissionOther : kinds;
}

/// Routes DevTools protocol answers to cra_browser_send_dev_tools_method's callbacks (one
/// observer per page, registered on first use). Refcounted apart from the page, so an answer
/// arriving after the page is gone finds nothing to call.
class DevToolsObserver : public CefDevToolsMessageObserver {
public:
    std::unordered_map<int, std::pair<void *, CraDevToolsResult>> pending;

    void OnDevToolsMethodResult(CefRefPtr<CefBrowser> browser, int message_id, bool success, const void *result,
                                size_t result_size) override {
        auto it = pending.find(message_id);
        if (it == pending.end()) return;
        auto [context, done] = it->second;
        pending.erase(it);
        if (done) done(context, success ? 1 : 0, static_cast<const char *>(result), result_size);
    }

    /// Every caller still waiting hears that no answer is coming.
    void FailAll() {
        auto waiting = std::move(pending);
        pending.clear();
        const char error[] = "{\"message\":\"the page closed\"}";
        for (auto &[id, call] : waiting)
            if (call.second) call.second(call.first, 0, error, sizeof error - 1);
    }

    IMPLEMENT_REFCOUNTING(DevToolsObserver);
};

// MARK: - Message pump

const UINT kMsgHaveWork = WM_USER + 1;
const int64_t kTimerDelayPlaceholder = INT_MAX;
const int64_t kMaxTimerDelay = 1000 / 30;  // Chromium asks again at least 30 times a second.
const UINT_PTR kTimerID = 1;

HWND g_pumpWindow = nullptr;
bool g_pumpTimerPending = false;
bool g_pumpActive = false;
bool g_pumpReentered = false;

void ScheduleWork(int64_t delay_ms) {
    if (g_pumpWindow) PostMessageW(g_pumpWindow, kMsgHaveWork, 0, static_cast<LPARAM>(delay_ms));
}

void KillPumpTimer() {
    if (!g_pumpTimerPending) return;
    KillTimer(g_pumpWindow, kTimerID);
    g_pumpTimerPending = false;
}

/// Returns true when CefDoMessageLoopWork was entered again from inside itself (a modal loop).
bool PerformWork() {
    if (g_pumpActive) {
        g_pumpReentered = true;
        return false;
    }
    g_pumpReentered = false;
    g_pumpActive = true;
    CefDoMessageLoopWork();
    g_pumpActive = false;
    return g_pumpReentered;
}

void DoWork() {
    if (PerformWork()) {
        ScheduleWork(0);
    } else if (!g_pumpTimerPending) {
        ScheduleWork(kTimerDelayPlaceholder);
    }
}

void OnScheduleWork(int64_t delay_ms) {
    if (delay_ms == kTimerDelayPlaceholder && g_pumpTimerPending) return;
    KillPumpTimer();
    if (delay_ms <= 0) {
        DoWork();
    } else {
        if (delay_ms > kMaxTimerDelay) delay_ms = kMaxTimerDelay;
        SetTimer(g_pumpWindow, kTimerID, static_cast<UINT>(delay_ms), nullptr);
        g_pumpTimerPending = true;
    }
}

LRESULT CALLBACK PumpWindowProc(HWND hwnd, UINT msg, WPARAM wparam, LPARAM lparam) {
    if (msg == kMsgHaveWork) {
        OnScheduleWork(static_cast<int64_t>(lparam));
        return 0;
    }
    if (msg == WM_TIMER && wparam == kTimerID) {
        KillPumpTimer();
        DoWork();
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wparam, lparam);
}

void CreatePumpWindow() {
    HINSTANCE instance = GetModuleHandleW(nullptr);
    WNDCLASSEXW wc = {};
    wc.cbSize = sizeof wc;
    wc.lpfnWndProc = PumpWindowProc;
    wc.hInstance = instance;
    wc.lpszClassName = L"CraCEFMessagePump";
    RegisterClassExW(&wc);
    g_pumpWindow = CreateWindowExW(0, wc.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, instance, nullptr);
}

// MARK: - Globals

class CraClient;
class DevToolsClient;

bool g_contextInitialized = false;
bool g_anotherInstanceNotified = false;
void *g_relaunchContext = nullptr;
CraRelaunchHandler g_relaunchHandler = nullptr;
std::set<CraBrowser *> g_browsers;
std::vector<CraBrowser *> g_pendingCreation;
uint64_t g_nextBrowserSerial = 1;
/// DevTools browsers Chromium hasn't finished closing (shutdown waits for them too).
int g_liveDevTools = 0;
/// The user undocked DevTools into a window of their own (the frontend's dock menu, which keeps
/// the choice in its own preferences): DevTools open there until they are docked again.
bool g_devToolsUndocked = false;

}  // namespace

// MARK: - CraBrowser

struct CraBrowser {
    CefRefPtr<CraClient> client;
    CefRefPtr<CefBrowser> browser;
    CraBrowserCallbacks callbacks{};
    HWND parent = nullptr;
    CefRect frame;
    bool visible = true;
    bool was_shown = false;  // its window has been put where the page goes, visible
    std::string pending_url;  // to create once Chromium's context is up
    std::string start_script;  // this browser's own document-start script, after the shared one
    bool is_popup_host = false;
    bool incognito = false;  // in the off-the-record profile
    std::wstring profile_path;  // a profile's folder; empty is Default
    bool close_requested = false;
    bool closed_by_page = false;
    bool focus_pending = false;  // focused before Chromium made the page: focus it once it is
    bool loading = false;
    bool committed = false;  // the main frame's current navigation has its answer
    int navigation_starts = 0;  // main-frame navigations started, redirects not counted
    ULONGLONG navigation_tick = 0;  // the last one's start (GetTickCount64), 0 for none yet
    std::string navigating_url;
    bool can_go_back = false;
    bool can_go_forward = false;
    bool capturing_media = false;
    bool fullscreen = false;  // the page is in HTML fullscreen (a video): no window drag from its top
    ULONGLONG last_press_tick = 0;  // the last left or middle press in the page (GetTickCount64), 0 for none yet
    int last_press_keys = 0;        // the keys held then: 1 Shift, 2 Ctrl, 4 Alt; 8 a middle press
    bool audio_muted = false;  // Cra's mute, kept across the page's navigations and its creation
    std::string current_url;
    std::string current_title;
    std::string favicon_downloaded;
    std::string returned;  // backing store for the strings the getters return
    uint64_t next_permission_id = 1;
    std::unordered_map<uint64_t, CefRefPtr<CefPermissionPromptCallback>> prompt_callbacks;
    std::unordered_map<uint64_t, std::pair<CefRefPtr<CefMediaAccessCallback>, uint32_t>> media_callbacks;
    CefRefPtr<DevToolsObserver> devtools;
    CefRefPtr<CefRegistration> devtools_registration;
    int next_devtools_id = 100000;  // clear of the ids Chromium's own clients use
    uint64_t serial = g_nextBrowserSerial++;  // tells a freed CraBrowser from a new one at its address

    // DevTools, the way Chrome docks them: the DevTools browser is a child window in the page's
    // place (`frame`), and its frontend (loaded with can_dock=true) draws the dock split and says
    // where the page goes (`devtools_bounds`, DIPs from its top left); the page window sits there,
    // above it, as Chrome's BrowserView lays the tab's contents over DevTools. Undocked, DevTools
    // are a window of their own and the page keeps its frame.
    CefRefPtr<CefBrowser> devtools_browser;
    CefRefPtr<DevToolsClient> devtools_client;
    bool devtools_hosted_docked = true;  // where the DevTools browser was made
    bool devtools_has_bounds = false;
    CefRect devtools_bounds;
    bool devtools_relocating = false;  // closing to open again docked or undocked
    bool devtools_quiet = false;  // that reopening: Swift heard of neither the close nor the open
    std::string devtools_action;
    // Arc's handle between the page and docked DevTools (#1762): a child window of `parent` that
    // Swift's DevToolsHandle places (dev_tools_handle_split) and drags (dev_tools_handle_drag).
    HWND devtools_handle = nullptr;
    int devtools_handle_side = 0;  // 1 right, 2 left, 3 bottom, 4 top; 0 none
    std::vector<std::pair<double, double>> handle_stops;  // (location, white level) across the strip
    double handle_dot = 6, handle_dot_white = 1, handle_dot_alpha = 0.1;
    bool handle_dragging = false;
    POINT handle_press{};

    /// Physical pixels per DIP on the parent window's monitor.
    double Scale() const {
        UINT dpi = parent ? GetDpiForWindow(parent) : 0;
        return dpi ? dpi / 96.0 : 1.0;
    }

    HWND DockedDevToolsWindow() const {
        return devtools_browser && devtools_hosted_docked ? devtools_browser->GetHost()->GetWindowHandle() : nullptr;
    }

    HWND cover = nullptr;  // the page's picture over it (CraPageCover.cpp)

    void Uncover() {
        if (cover && IsWindow(cover)) DestroyWindow(cover);
        cover = nullptr;
    }

    int canvas = -1;                // the colour in the page's place until it has drawn (cra_browser_set_canvas), 0xRRGGBB
    HWND canvas_window = nullptr;  // CraPageCanvasPlace's

    void HideCanvas() {
        if (canvas_window && IsWindow(canvas_window)) DestroyWindow(canvas_window);
        canvas_window = nullptr;
    }
    void EndCanvas() {
        canvas = -1;
        HideCanvas();
    }
    /// The canvas over `page`, whose window is `hwnd` (null: not made yet), while there is one and the page shows.
    void PlaceCanvas(const CefRect &page, HWND hwnd) {
        if (canvas < 0 || !visible || close_requested || page.width <= 0 || page.height <= 0) return HideCanvas();
        if (canvas_window && !IsWindow(canvas_window)) canvas_window = nullptr;
        canvas_window = CraPageCanvasPlace(canvas_window, parent, hwnd, page.x, page.y, page.width, page.height,
                                           RGB((canvas >> 16) & 0xFF, (canvas >> 8) & 0xFF, canvas & 0xFF));
    }

    void ApplyFrame() {
        Uncover();  // it was the page at its old size and place
        HWND hwnd = browser ? browser->GetHost()->GetWindowHandle() : nullptr;
        if (!hwnd) return PlaceCanvas(frame, nullptr);
        UINT flags = SWP_NOACTIVATE | (visible ? SWP_SHOWWINDOW : SWP_HIDEWINDOW);
        HWND devtools = DockedDevToolsWindow();
        if (visible) was_shown = true;
        CefRect page = FirstPlace();
        if (devtools && devtools_has_bounds) {
            double s = Scale();
            int x = static_cast<int>(devtools_bounds.x * s + 0.5), y = static_cast<int>(devtools_bounds.y * s + 0.5);
            int right = static_cast<int>((devtools_bounds.x + devtools_bounds.width) * s + 0.5);
            int bottom = static_cast<int>((devtools_bounds.y + devtools_bounds.height) * s + 0.5);
            x = std::clamp(x, 0, frame.width);
            y = std::clamp(y, 0, frame.height);
            right = std::clamp(right, x, frame.width);
            bottom = std::clamp(bottom, y, frame.height);
            page = CefRect(frame.x + x, frame.y + y, right - x, bottom - y);
        }
        // Arc's handle takes its share of the room the frontend left the page (Swift's DevToolsHandle).
        int side = 0;
        CefRect strip;
        if (devtools && devtools_has_bounds && callbacks.dev_tools_handle_split) {
            double s = Scale();
            CraRectD room{(page.x - frame.x) / s, (page.y - frame.y) / s, page.width / s, page.height / s}, p{}, h{};
            side = callbacks.dev_tools_handle_split(callbacks.context, &room, frame.width / s, frame.height / s, &p, &h);
            if (side) {
                page = Pixels(p);
                strip = Pixels(h);
            }
        }
        // Above WinUI's content bridge window, which covers the whole client area.
        SetWindowPos(hwnd, HWND_TOP, page.x, page.y, page.width, page.height, flags);
        HWND below = PlaceDevToolsHandle(side, strip, hwnd, flags);
        // Docked DevTools fill the page's place, under the page (and the handle).
        if (devtools) SetWindowPos(devtools, below, frame.x, frame.y, frame.width, frame.height, flags);
        PlaceCanvas(page, hwnd);
    }

    /// The page's place, or out of the window's sight for one that is hidden and has never been shown: a spare's blank
    /// page blinked over the page on screen until HideWhenMade caught it (PC test, 22 Dec 2026).
    CefRect FirstPlace() const {
        return visible || was_shown ? frame : CefRect(CraPageAside(frame.width), frame.y, frame.width, frame.height);
    }

    /// A rectangle in DIPs from the frame's top left, in the parent's pixels.
    CefRect Pixels(const CraRectD &r) const {
        double s = Scale();
        int x = static_cast<int>(r.x * s + 0.5), y = static_cast<int>(r.y * s + 0.5);
        int right = static_cast<int>((r.x + r.width) * s + 0.5), bottom = static_cast<int>((r.y + r.height) * s + 0.5);
        return CefRect(frame.x + x, frame.y + y, std::max(0, right - x), std::max(0, bottom - y));
    }

    /// Shows the handle at `strip` on `side` right under `page`, or hides it (side 0). Returns the
    /// window DevTools go under.
    HWND PlaceDevToolsHandle(int side, const CefRect &strip, HWND page, UINT flags);
    void DestroyDevToolsHandle() {
        if (devtools_handle && IsWindow(devtools_handle)) {
            SetWindowLongPtrW(devtools_handle, GWLP_USERDATA, 0);
            DestroyWindow(devtools_handle);
        }
        devtools_handle = nullptr;
        devtools_handle_side = 0;
        handle_dragging = false;
    }

    /// The frontend's own API, which Chrome's DevToolsWindow::DoAction calls through DevToolsAPI.
    void RunDevToolsAction() {
        if (devtools_action.empty() || !devtools_browser) return;
        std::string action = devtools_action;
        devtools_action.clear();
        std::string call;
        if (action == "inspect") {
            call = "enterInspectElementMode()";
        } else if (action == "console" || action == "network" || action == "elements") {
            call = "showPanel('" + action + "')";
        } else {
            return;
        }
        // Hooked frontends run it on loadCompleted (or at once once loaded); one loaded before the
        // hooks went in never reports it, so the call goes out after 3 s regardless.
        std::string js = "(function(){var h=window.InspectorFrontendHost,done=false;"
                         "function run(){if(done)return;done=true;var a=window.InspectorFrontendAPI;if(a)a." + call + ";}"
                         "if(!h||h.__craLoaded){run();return;}(h.__craRun=h.__craRun||[]).push(run);setTimeout(run,3000);})();";
        CefRefPtr<CefFrame> f = devtools_browser->GetMainFrame();
        if (f) f->ExecuteJavaScript(js, f->GetURL(), 0);
    }

    void Create();
    void Finish();
};

namespace {

class FaviconCallback : public CefDownloadImageCallback {
public:
    FaviconCallback(CraBrowser *owner, std::string url) : owner_(owner), url_(std::move(url)) {}

    void OnDownloadImageFinished(const CefString &image_url, int http_status_code, CefRefPtr<CefImage> image) override {
        if (!g_browsers.count(owner_) || owner_->close_requested || !image || image->IsEmpty()) return;
        int w = 0, h = 0;
        CefRefPtr<CefBinaryValue> png = image->GetAsPNG(2.0f, true, w, h);
        if (!png || png->GetSize() == 0) png = image->GetAsPNG(1.0f, true, w, h);
        if (!png || png->GetSize() == 0) return;
        std::vector<uint8_t> bytes(png->GetSize());
        png->GetData(bytes.data(), bytes.size(), 0);
        owner_->favicon_downloaded = url_;
        auto &cb = owner_->callbacks;
        if (cb.favicon_loaded) cb.favicon_loaded(cb.context, image_url.ToString().c_str(), bytes.data(), bytes.size());
    }

private:
    CraBrowser *owner_;
    std::string url_;
    IMPLEMENT_REFCOUNTING(FaviconCallback);
};

/// Chrome's own tab and window commands, which a Chrome-style browser (a page, or its DevTools)
/// runs for a key Cra leaves alone (Ctrl+T once the user moves New Tab elsewhere, Ctrl+N,
/// Ctrl+H...): each would open a bare Chromium window beside Cra's. Cra has its own versions.
bool IsBlockedChromeCommand(int command_id) {
    static const std::set<int> blocked = [] {
        std::set<int> ids;
        for (const char *name : {"IDC_NEW_TAB", "IDC_NEW_WINDOW", "IDC_NEW_INCOGNITO_WINDOW", "IDC_RESTORE_TAB",
                                 "IDC_CLOSE_TAB", "IDC_CLOSE_WINDOW", "IDC_EXIT", "IDC_SELECT_NEXT_TAB",
                                 "IDC_SELECT_PREVIOUS_TAB", "IDC_SELECT_TAB_0", "IDC_SELECT_TAB_1", "IDC_SELECT_TAB_2",
                                 "IDC_SELECT_TAB_3", "IDC_SELECT_TAB_4", "IDC_SELECT_TAB_5", "IDC_SELECT_TAB_6",
                                 "IDC_SELECT_TAB_7", "IDC_SELECT_LAST_TAB", "IDC_MOVE_TAB_NEXT", "IDC_MOVE_TAB_PREVIOUS",
                                 "IDC_DUPLICATE_TAB", "IDC_PIN_TARGET_TAB", "IDC_SHOW_HISTORY", "IDC_SHOW_DOWNLOADS",
                                 "IDC_SHOW_BOOKMARK_MANAGER", "IDC_BOOKMARK_THIS_TAB", "IDC_BOOKMARK_ALL_TABS",
                                 "IDC_SHOW_BOOKMARK_BAR", "IDC_OPTIONS", "IDC_CLEAR_BROWSING_DATA", "IDC_FOCUS_LOCATION",
                                 "IDC_FOCUS_SEARCH", "IDC_FOCUS_TOOLBAR", "IDC_FOCUS_BOOKMARKS", "IDC_SHOW_APP_MENU",
                                 "IDC_MANAGE_EXTENSIONS", "IDC_TASK_MANAGER", "IDC_HELP_PAGE_VIA_KEYBOARD",
                                 "IDC_FEEDBACK", "IDC_SHOW_AVATAR_MENU", "IDC_TOGGLE_FULLSCREEN_TOOLBAR"}) {
            int id = cef_id_for_command_id_name(name);
            if (id > 0) ids.insert(id);  // a name this Chromium lacks maps to -1
        }
        return ids;
    }();
    return blocked.count(command_id) > 0;
}

/// A key press as the C surface reports it.
CraKeyEvent KeyEventOf(const CefKeyEvent &event, CefEventHandle os_event) {
    CraKeyEvent e{};
    e.key_code = event.windows_key_code;
    e.modifiers = event.modifiers & (EVENTFLAG_SHIFT_DOWN | EVENTFLAG_CONTROL_DOWN | EVENTFLAG_ALT_DOWN);
    // Bit 30 of a WM_KEYDOWN's lParam: the key was already down.
    if (os_event) e.is_repeat = (os_event->lParam & (1 << 30)) ? 1 : 0;
    return e;
}

// MARK: - DevTools

// Chrome's DevTools the way Arc (plain Chromium) shows them, as on the Mac (CraCEF.mm): the
// frontend runs with can_dock=true, draws the dock split and the device toolbar itself, and tells
// the embedder where the page goes (InspectorFrontendHost.setInspectedPageBounds). CEF opens
// Chrome-style DevTools as an undockable popup, so the frontend is loaded again once with
// can_dock=true and its embedder calls are mirrored to the bridge as console messages. Its dock
// state comes from its own preferences when it loads, then from setIsDocked when the user picks
// another side or undocks.
const char kDevToolsHooks[] =
    "(function(){var h=window.InspectorFrontendHost;if(!h||h.__cra)return;h.__cra=1;"
    "function find(root,sel){var r=root.querySelector(sel);if(r)return r;var all=root.querySelectorAll('*');"
    "for(var i=0;i<all.length;i++){if(all[i].shadowRoot){var f=find(all[i].shadowRoot,sel);if(f)return f;}}return null;}"
    "h.closeWindow=function(){console.log('__cra_devtools_close');};"
    // Chrome asks the frontend for a panel or the element picker once it reports loadCompleted
    // (DevToolsWindow::DoAction); RunDevToolsAction queues on __craRun until then.
    "var lc=h.loadCompleted;h.loadCompleted=function(){var r=lc&&lc.apply(h,arguments);h.__craLoaded=1;"
    "var q=h.__craRun||[];h.__craRun=[];q.forEach(function(f){f();});return r;};"
    // The panel on show, so Console and Network can tell a switch from a close (GitHub #138):
    // the main tab bar is the one with Elements; its selected tab is #tab-<panel>. A panel opened
    // from the » overflow of a narrow docked frontend comes in as a new tab, hence childList.
    "(function(){var now=null,n=0,w=setInterval(function(){var e=find(document,'#tab-elements'),tabs=e&&e.parentNode;"
    "if(tabs){clearInterval(w);var report=function(){var t=tabs.querySelector('.tabbed-pane-header-tab.selected');"
    "var p=t&&t.id.indexOf('tab-')==0?t.id.slice(4):null;if(p&&p!==now){now=p;console.log('__cra_devtools_panel:'+p);}};"
    "report();new MutationObserver(report).observe(tabs,{attributes:true,childList:true,subtree:true,attributeFilter:['class']});return;}"
    "if(++n>200)clearInterval(w);},150);})();"
    "if(!/[?&]can_dock=/.test(location.search))return;"
    "var sent=false;"
    "h.setInspectedPageBounds=function(b){sent=true;try{console.log('__cra_devtools_bounds:'+JSON.stringify({x:b.x,y:b.y,width:b.width,height:b.height}));}catch(e){}};"
    // Chrome never hears about docking: the bridge owns the layout. The frontend only needs the
    // acknowledgement (DockController waits for it before relayout).
    "h.setIsDocked=function(d,cb){console.log('__cra_devtools_docked:'+(d?1:0));if(cb)setTimeout(function(){cb();},0);};"
    // Docked frontends re-send the placeholder on resize.
    "window.dispatchEvent(new Event('resize'));"
    // Where the frontend means to be: its saved dock side ('\"right\"', '\"undocked\"'...; right
    // when it has none). Without getPreferences, a frontend that sent no placeholder is undocked.
    "var told=false;function tell(d){if(told)return;told=true;console.log('__cra_devtools_docked:'+(d?1:0));}"
    "if(h.getPreferences){try{h.getPreferences(function(p){var d=true;try{var s=p&&p.currentDockState;"
    "if(s)d=JSON.parse(s)!=='undocked';}catch(e){}tell(d);});}catch(e){tell(true);}}"
    "else{setTimeout(function(){tell(sent);},600);}"
    "})();";

/// Opens a page's DevTools again after they closed to move (docked to undocked or back). Posted:
/// a browser can't open DevTools from inside its DevTools' close.
class ReopenDevTools : public CefTask {
public:
    ReopenDevTools(CraBrowser *owner, uint64_t serial) : owner_(owner), serial_(serial) {}
    void Execute() override {
        CraBrowser *o = owner_;
        if (!g_browsers.count(o) || o->serial != serial_ || o->close_requested || !o->browser) return;
        o->browser->GetHost()->ShowDevTools(CefWindowInfo(), nullptr, CefBrowserSettings(), CefPoint());
    }

private:
    CraBrowser *owner_;
    uint64_t serial_;
    IMPLEMENT_REFCOUNTING(ReopenDevTools);
};

/// Mutes a page again after a navigation's other observers ran (Chrome's
/// SoundContentSettingObserver unmutes a tab when it navigates; the Mac's keepAudioMuted).
class KeepAudioMuted : public CefTask {
public:
    KeepAudioMuted(CraBrowser *owner, uint64_t serial) : owner_(owner), serial_(serial) {}
    void Execute() override {
        CraBrowser *o = owner_;
        if (!g_browsers.count(o) || o->serial != serial_ || !o->audio_muted || !o->browser) return;
        if (!o->browser->GetHost()->IsAudioMuted()) o->browser->GetHost()->SetAudioMuted(true);
    }

private:
    CraBrowser *owner_;
    uint64_t serial_;
    IMPLEMENT_REFCOUNTING(KeepAudioMuted);
};

/// A hidden page's window, hidden once Chromium has one: a Chrome-style child browser shows its
/// window itself, after OnAfterCreated, whatever style it was asked for, so a spare page made
/// ahead sat visible on top of the window's page and toolbar (PC test, 24 Nov 2026). Applies the
/// frame (and so the hiding) again every 10 ms for up to 2 s.
class HideWhenMade : public CefTask {
public:
    HideWhenMade(CraBrowser *owner, uint64_t serial, int ticksLeft) : owner_(owner), serial_(serial), ticks_(ticksLeft) {}
    void Execute() override {
        CraBrowser *o = owner_;
        if (!g_browsers.count(o) || o->serial != serial_ || o->close_requested || !o->browser || o->visible) return;
        HWND hwnd = o->browser->GetHost()->GetWindowHandle();
        if (hwnd && IsWindowVisible(hwnd)) o->ApplyFrame();
        if (ticks_ > 0) CefPostDelayedTask(TID_UI, new HideWhenMade(o, serial_, ticks_ - 1), 10);
    }

private:
    CraBrowser *owner_;
    uint64_t serial_;
    int ticks_;
    IMPLEMENT_REFCOUNTING(HideWhenMade);
};

/// A new page's canvas, kept over the page: Chromium makes and shows the page's window by itself, after OnAfterCreated,
/// on top of what is there, and its white covered the canvas in a Peek, a Little Window and a link's own tab (PC test,
/// 22 Dec 2026). Runs while there is a canvas.
class KeepCanvas : public CefTask {
public:
    KeepCanvas(CraBrowser *owner, uint64_t serial, int ticks) : owner_(owner), serial_(serial), ticks_(ticks) {}
    void Execute() override {
        CraBrowser *o = owner_;
        if (!g_browsers.count(o) || o->serial != serial_ || o->canvas < 0) return;
        HWND page = o->browser ? o->browser->GetHost()->GetWindowHandle() : nullptr;
        if (page && o->canvas_window && !CraPageCanvasCovers(o->canvas_window, page)) o->ApplyFrame();
        CefPostDelayedTask(TID_UI, new KeepCanvas(o, serial_, ticks_ + 1), ticks_ < 300 ? 10 : 100);
    }

private:
    CraBrowser *owner_;
    uint64_t serial_;
    int ticks_;
    IMPLEMENT_REFCOUNTING(KeepCanvas);
};

/// Closes a page asked to close before Chromium had made it, a moment after OnAfterCreated:
/// closing it from inside OnAfterCreated left the Chrome-style browser's tab strip half made, and
/// its close crashed in Browser::TabStripEmpty (PC test, 24 Nov 2026: an extension popup closed
/// as it opened).
class CloseAfterCreated : public CefTask {
public:
    explicit CloseAfterCreated(CefRefPtr<CefBrowser> browser) : browser_(browser) {}
    void Execute() override {
        if (browser_ && browser_->IsValid()) browser_->GetHost()->CloseBrowser(true);
    }

private:
    CefRefPtr<CefBrowser> browser_;
    IMPLEMENT_REFCOUNTING(CloseAfterCreated);
};

/// A page's DevTools browser (made through OnBeforeDevToolsPopup). Detached when its page goes.
class DevToolsClient : public CefClient,
                       public CefLifeSpanHandler,
                       public CefLoadHandler,
                       public CefDisplayHandler,
                       public CefKeyboardHandler,
                       public CefCommandHandler {
public:
    explicit DevToolsClient(CraBrowser *owner) : owner_(owner) {}
    void Detach() { owner_ = nullptr; }

    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
    CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
    CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
    CefRefPtr<CefCommandHandler> GetCommandHandler() override { return this; }

    // The frontend's own helper pages (device_mode_emulation_frame.html) would become stray
    // windows; Chrome never shows them either. A link it opens (a source map, a doc page) goes to
    // a new tab.
    bool OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int popup_id,
                       const CefString &target_url, const CefString &target_frame_name,
                       WindowOpenDisposition target_disposition, bool user_gesture,
                       const CefPopupFeatures &popupFeatures, CefWindowInfo &windowInfo, CefRefPtr<CefClient> &client,
                       CefBrowserSettings &settings, CefRefPtr<CefDictionaryValue> &extra_info,
                       bool *no_javascript_access) override {
        std::string url = target_url.ToString();
        if (url.rfind("devtools://", 0) == 0 || url.empty() || url == "about:blank") return true;
        CraBrowser *o = Live();
        if (o && o->callbacks.new_tab_requested) o->callbacks.new_tab_requested(o->callbacks.context, url.c_str(), 0);
        return true;
    }

    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
        CEF_REQUIRE_UI_THREAD();
        g_liveDevTools++;
        CraBrowser *o = Live();
        if (!o) return;  // its page is closing, and takes DevTools with it
        o->devtools_browser = browser;
        o->devtools_has_bounds = false;
        o->ApplyFrame();
        // The frontend may already be loaded by now.
        CefRefPtr<CefFrame> main = browser->GetMainFrame();
        if (main && !browser->IsLoading()) Prepare(main);
        if (o->devtools_quiet) {
            o->devtools_quiet = false;
        } else if (o->callbacks.dev_tools_opened) {
            o->callbacks.dev_tools_opened(o->callbacks.context);
        }
    }

    bool DoClose(CefRefPtr<CefBrowser> browser) override { return false; }

    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
        CEF_REQUIRE_UI_THREAD();
        g_liveDevTools--;
        CefRefPtr<DevToolsClient> keep(this);  // the owner may hold the last other reference
        CraBrowser *o = owner_;
        if (!o) return;
        if (o->devtools_browser && o->devtools_browser->IsSame(browser)) o->devtools_browser = nullptr;
        if (o->devtools_client.get() == this) o->devtools_client = nullptr;
        owner_ = nullptr;
        o->devtools_has_bounds = false;
        if (o->close_requested) return;
        o->ApplyFrame();  // the page takes its whole place again
        if (o->devtools_relocating) {
            o->devtools_relocating = false;
            o->devtools_quiet = true;
            CefPostTask(TID_UI, new ReopenDevTools(o, o->serial));
            return;
        }
        o->devtools_quiet = false;
        if (o->callbacks.dev_tools_closed) o->callbacks.dev_tools_closed(o->callbacks.context);
    }

    void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, TransitionType transition_type) override {
        // Chrome picks the frontend URL, so the earliest point to swap in can_dock=true is the
        // first load's start: the frontend app then loads once instead of twice.
        if (frame->IsMain()) MakeDockable(frame);
    }

    void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int httpStatusCode) override {
        if (frame->IsMain()) Prepare(frame);
    }

    bool OnConsoleMessage(CefRefPtr<CefBrowser> browser, cef_log_severity_t level, const CefString &message,
                          const CefString &source, int line) override {
        static const std::string kClose = "__cra_devtools_close", kBounds = "__cra_devtools_bounds:",
                                 kDocked = "__cra_devtools_docked:", kPanel = "__cra_devtools_panel:";
        std::string m = message.ToString();
        bool bounds = m.rfind(kBounds, 0) == 0, docked = m.rfind(kDocked, 0) == 0, panel = m.rfind(kPanel, 0) == 0;
        if (m != kClose && !bounds && !docked && !panel) return false;
        CraBrowser *o = Live();
        if (!o || !o->browser || !o->devtools_browser || !o->devtools_browser->IsSame(browser)) return true;
        if (m == kClose) {
            o->devtools_relocating = false;
            o->browser->GetHost()->CloseDevTools();
        } else if (bounds) {
            CefRefPtr<CefValue> value = CefParseJSON(m.substr(kBounds.size()), JSON_PARSER_RFC);
            if (value && value->GetType() == VTYPE_DICTIONARY) {
                CefRefPtr<CefDictionaryValue> d = value->GetDictionary();
                auto number = [&](const char *key) {
                    return d->GetType(key) == VTYPE_INT ? d->GetInt(key) : static_cast<int>(d->GetDouble(key) + 0.5);
                };
                o->devtools_bounds = CefRect(number("x"), number("y"), number("width"), number("height"));
                o->devtools_has_bounds = true;
                o->ApplyFrame();
            }
        } else if (docked) {
            bool dock = m.size() > kDocked.size() && m[kDocked.size()] == '1';
            g_devToolsUndocked = !dock;
            if (o->devtools_relocating) return true;
            if (dock != o->devtools_hosted_docked) {
                // In the wrong place: close and open again where the frontend wants to be.
                o->devtools_relocating = true;
                o->browser->GetHost()->CloseDevTools();
            } else if (!dock) {
                o->devtools_has_bounds = false;
                o->ApplyFrame();
            }
        } else if (o->callbacks.dev_tools_panel) {
            o->callbacks.dev_tools_panel(o->callbacks.context, m.c_str() + kPanel.size());
        }
        return true;
    }

    bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser, const CefKeyEvent &event, CefEventHandle os_event,
                       bool *is_keyboard_shortcut) override {
        CraBrowser *o = Live();
        if (!o || event.type != KEYEVENT_RAWKEYDOWN || !o->callbacks.dev_tools_key_event) return false;
        CraKeyEvent e = KeyEventOf(event, os_event);
        return o->callbacks.dev_tools_key_event(o->callbacks.context, &e) != 0;
    }

    bool OnChromeCommand(CefRefPtr<CefBrowser> browser, int command_id, cef_window_open_disposition_t disposition) override {
        return IsBlockedChromeCommand(command_id);
    }

private:
    CraBrowser *Live() const { return owner_ && !owner_->close_requested ? owner_ : nullptr; }

    static bool IsFrontend(const std::string &url) {
        // Only the main frontend; helper pages it opens must not report dock state or bounds.
        return url.rfind("devtools://", 0) == 0 &&
               (url.find("/devtools_app.html") != std::string::npos || url.find("/inspector.html") != std::string::npos);
    }

    // A Chrome-style frontend opens undockable; load it again with can_dock=true (once).
    bool MakeDockable(CefRefPtr<CefFrame> frame) {
        std::string url = frame->GetURL().ToString();
        if (reloaded_ || !IsFrontend(url) || url.find("can_dock=") != std::string::npos) return false;
        reloaded_ = true;
        frame->LoadURL(url + (url.find('?') == std::string::npos ? "?" : "&") + "can_dock=true");
        return true;
    }

    // Hooks the dockable frontend once it has loaded, then runs the action waiting for it.
    void Prepare(CefRefPtr<CefFrame> frame) {
        std::string url = frame->GetURL().ToString();
        if (!IsFrontend(url) || MakeDockable(frame)) return;
        // The undockable load that MakeDockable replaced still reports its end.
        if (reloaded_ && url.find("can_dock=") == std::string::npos) return;
        frame->ExecuteJavaScript(kDevToolsHooks, frame->GetURL(), 0);
        if (CraBrowser *o = Live()) o->RunDevToolsAction();
    }

    CraBrowser *owner_;
    bool reloaded_ = false;
    IMPLEMENT_REFCOUNTING(DevToolsClient);
};

/// Cancels a page's third-party requests to listed ad and tracker domains, as the Mac's
/// CraContentBlockingHandler does (IO thread; the list and the switch are global atomics).
/// A top-level page always loads.
class ContentBlockingHandler : public CefResourceRequestHandler {
public:
    ReturnValue OnBeforeResourceLoad(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                                     CefRefPtr<CefCallback> callback) override {
        if (!cra_blocker::Enabled().load(std::memory_order_relaxed)) return RV_CONTINUE;
        if (!browser || request->GetResourceType() == RT_MAIN_FRAME) return RV_CONTINUE;
        CefRefPtr<CefFrame> top = browser->GetMainFrame();
        if (!top) return RV_CONTINUE;
        std::string pageHost = cra_blocker::WebHost(top->GetURL().ToString());
        std::string requestHost = cra_blocker::WebHost(request->GetURL().ToString());
        return cra_blocker::ShouldBlock(requestHost, pageHost) ? RV_CANCEL : RV_CONTINUE;
    }

private:
    IMPLEMENT_REFCOUNTING(ContentBlockingHandler);
};

/// A script every page runs as it commits (cra_cef_set_page_start_script): the cookie banner
/// stylesheet, while that setting is on. Set on the UI thread, read on it as pages commit.
std::mutex g_pageStartScriptLock;
std::string g_pageStartScript;
// A recorder that must run before the page's scripts (tab sleeping's trusted input and Web Audio).
// CreateBrowser/OnBeforePopup carry a snapshot to the renderer, including new renderer processes
// on cross-origin navigation. Unlike the commit script, this one is set once before pages open.
std::string g_documentStartScript;
constexpr char kDocumentStartScriptKey[] = "cra.documentStartScript";
// One browser's own document-start script (cra_browser_create_with_start_script): an extension
// popup's chrome.tabs shim (CraCore ExtensionPopupTabs).
constexpr char kBrowserStartScriptKey[] = "cra.browserStartScript";

CefRefPtr<CefDictionaryValue> DocumentStartInfo(CefRefPtr<CefDictionaryValue> existing = nullptr) {
    std::lock_guard<std::mutex> lock(g_pageStartScriptLock);
    auto extra = existing ? existing->Copy(false) : CefDictionaryValue::Create();
    extra->SetString(kDocumentStartScriptKey, g_documentStartScript);
    return extra;
}

/// A shared boost's address (CraCore SharedBoost.installScheme); Chromium lowercases an address's scheme.
bool IsBoostLink(const std::string &url) { return url.rfind("cra-boost:", 0) == 0; }

/// The page menu's "Open Link in New Tab" leaves the page in front (Arc, #276) unless Settings ▸
/// Tabs says to switch (cra_cef_set_link_menu_background). Ctrl-click and Ctrl+Shift-click say
/// what they want and don't follow it.
std::atomic<bool> g_linkMenuBackground{true};
/// Cra's own "Open Link in New Tab" in Chrome's page menu, in place of Chrome's.
constexpr int kMenuOpenLinkNewTab = MENU_ID_USER_FIRST + 1;
/// Open Link in Split View and Open Link in Little Window (CraCore LinkMenuExtra), under New Window.
constexpr int kMenuOpenLinkSplitView = MENU_ID_USER_FIRST + 2;
constexpr int kMenuOpenLinkLittleWindow = MENU_ID_USER_FIRST + 3;

std::string PageStartScript() {
    std::lock_guard<std::mutex> lock(g_pageStartScriptLock);
    return g_pageStartScript;
}

std::string ProfileFolderName(CefRefPtr<CefBrowser> browser);

/// One page (or a popup host waiting for its popup). Holds its CraBrowser until OnBeforeClose.
class CraClient : public CefClient,
                  public CefDisplayHandler,
                  public CefLifeSpanHandler,
                  public CefLoadHandler,
                  public CefRequestHandler,
                  public CefKeyboardHandler,
                  public CefDownloadHandler,
                  public CefFocusHandler,
                  public CefPermissionHandler,
                  public CefFindHandler,
                  public CefCommandHandler,
                  public CefContextMenuHandler {
public:
    explicit CraClient(CraBrowser *owner) : owner_(owner) {}
    void Detach() { owner_ = nullptr; }

    CefRefPtr<CefDisplayHandler> GetDisplayHandler() override { return this; }
    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefLoadHandler> GetLoadHandler() override { return this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }
    CefRefPtr<CefKeyboardHandler> GetKeyboardHandler() override { return this; }
    CefRefPtr<CefDownloadHandler> GetDownloadHandler() override { return this; }
    CefRefPtr<CefFocusHandler> GetFocusHandler() override { return this; }
    CefRefPtr<CefPermissionHandler> GetPermissionHandler() override { return this; }
    CefRefPtr<CefFindHandler> GetFindHandler() override { return this; }
    CefRefPtr<CefCommandHandler> GetCommandHandler() override { return this; }
    CefRefPtr<CefContextMenuHandler> GetContextMenuHandler() override { return this; }

    // Page menu -----------------------------------------------------------

    /// Chrome's page menu, with its "Open Link in New Tab" swapped for Cra's under the same
    /// (localized) label, which follows the setting (the Mac's MakeArcMenu, LinkMenu), and Arc's
    /// Open Link in Split View and in Little Window under New Window (the Mac's BuildArcMenu).
    void OnBeforeContextMenu(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefContextMenuParams> params,
                             CefRefPtr<CefMenuModel> model) override {
        if (params->GetLinkUrl().empty()) return;
        static const int newTabID = cef_id_for_command_id_name("IDC_CONTENT_CONTEXT_OPENLINKNEWTAB");
        static const int newWindowID = cef_id_for_command_id_name("IDC_CONTENT_CONTEXT_OPENLINKNEWWINDOW");
        static const int chromeSplitID = cef_id_for_command_id_name("IDC_CONTENT_CONTEXT_OPENLINKSPLITVIEW");
        if (int index = newTabID > 0 ? static_cast<int>(model->GetIndexOf(newTabID)) : -1; index >= 0) {
            CefString label = model->GetLabelAt(static_cast<size_t>(index));
            model->RemoveAt(static_cast<size_t>(index));
            model->InsertItemAt(static_cast<size_t>(index), kMenuOpenLinkNewTab, label.empty() ? CefString("Open link in new tab") : label);
        }
        // Chrome's own split view opens in a Chrome window Cra doesn't show.
        if (chromeSplitID > 0) model->Remove(chromeSplitID);
        CraBrowser *o = Live();
        const int extras = o && o->callbacks.link_menu_items ? o->callbacks.link_menu_items(o->callbacks.context) : 0;
        int at = newWindowID > 0 ? static_cast<int>(model->GetIndexOf(newWindowID)) : -1;
        if (at < 0) at = static_cast<int>(model->GetIndexOf(kMenuOpenLinkNewTab));
        if (at < 0) return;
        if (extras & 1) model->InsertItemAt(static_cast<size_t>(++at), kMenuOpenLinkSplitView, "Open Link in Split View");
        if (extras & 2) model->InsertItemAt(static_cast<size_t>(++at), kMenuOpenLinkLittleWindow, "Open Link in Little Window");
    }

    bool OnContextMenuCommand(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefContextMenuParams> params,
                              int command_id, EventFlags event_flags) override {
        CraBrowser *o = Live();
        // Chrome-style commands use mapped IDC ids; MENU_ID_VIEW_SOURCE is the CEF menu's
        // equivalent. Pass the raw page or frame URL to Swift's shared ViewSource policy.
        static const int pageSourceID = cef_id_for_command_id_name("IDC_VIEW_SOURCE");
        static const int frameSourceID = cef_id_for_command_id_name("IDC_CONTENT_CONTEXT_VIEWFRAMESOURCE");
        const bool frameSource = frameSourceID > 0 && command_id == frameSourceID;
        if (command_id == MENU_ID_VIEW_SOURCE || (pageSourceID > 0 && command_id == pageSourceID) || frameSource) {
            if (o && o->callbacks.view_source_requested)
                o->callbacks.view_source_requested(o->callbacks.context,
                                                   (frameSource ? params->GetFrameUrl() : params->GetPageUrl()).ToString().c_str());
            return true;
        }
        if (command_id == kMenuOpenLinkSplitView || command_id == kMenuOpenLinkLittleWindow) {
            if (o && o->callbacks.link_menu_chosen)
                o->callbacks.link_menu_chosen(o->callbacks.context, params->GetLinkUrl().ToString().c_str(),
                                              command_id == kMenuOpenLinkSplitView ? 1 : 2);
            return true;
        }
        if (command_id != kMenuOpenLinkNewTab) return false;
        if (o && o->callbacks.new_tab_requested)
            o->callbacks.new_tab_requested(o->callbacks.context, params->GetLinkUrl().ToString().c_str(),
                                           g_linkMenuBackground.load() ? 1 : 0);
        return true;
    }

    // Life span -----------------------------------------------------------

    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override {
        CEF_REQUIRE_UI_THREAD();
        CraBrowser *o = owner_;
        if (!o) {
            browser->GetHost()->CloseBrowser(true);
            return;
        }
        o->browser = browser;
        o->ApplyFrame();
        DefaultWhiteBackground(browser);
        if (!o->visible) {
            browser->GetHost()->WasHidden(true);
            CefPostTask(TID_UI, new HideWhenMade(o, o->serial, 200));
        }
        if (o->focus_pending && o->visible) cra_browser_set_focused(o, 1);
        o->focus_pending = false;
        if (o->audio_muted) browser->GetHost()->SetAudioMuted(true);
        if (o->close_requested) CefPostDelayedTask(TID_UI, new CloseAfterCreated(browser), 50);
    }

    bool DoClose(CefRefPtr<CefBrowser> browser) override {
        return false;  // let CEF destroy the window
    }

    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override {
        CEF_REQUIRE_UI_THREAD();
        CraBrowser *o = owner_;
        if (!o) return;
        // window.close() from the page, as opposed to cra_browser_close. Read here, not in DoClose: every close
        // comes through here.
        o->closed_by_page = !o->close_requested;
        o->browser = nullptr;
        o->Finish();
    }

    bool OnBeforePopup(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int popup_id,
                       const CefString &target_url, const CefString &target_frame_name,
                       WindowOpenDisposition target_disposition, bool user_gesture,
                       const CefPopupFeatures &popupFeatures, CefWindowInfo &windowInfo, CefRefPtr<CefClient> &client,
                       CefBrowserSettings &settings, CefRefPtr<CefDictionaryValue> &extra_info,
                       bool *no_javascript_access) override {
        CEF_REQUIRE_UI_THREAD();
        CraBrowser *o = owner_;
        if (!o || o->close_requested || !o->callbacks.popup_host_requested) return true;
        // A target=_blank link the user clicked (Shift-clicked: a new window) may open in a
        // Peek; window.open with features (a sign-in popup) is CEF_WOD_NEW_POPUP and stays one.
        if (user_gesture && o->callbacks.opens_peek &&
            (target_disposition == CEF_WOD_NEW_FOREGROUND_TAB || target_disposition == CEF_WOD_NEW_WINDOW) &&
            o->callbacks.opens_peek(o->callbacks.context, target_url.ToString().c_str(), target_disposition == CEF_WOD_NEW_WINDOW ? 1 : 0,
                                    target_disposition == CEF_WOD_NEW_FOREGROUND_TAB ? 1 : 0))
            return true;
        bool background = target_disposition == CEF_WOD_NEW_BACKGROUND_TAB;
        CraBrowser *host = o->callbacks.popup_host_requested(o->callbacks.context, target_url.ToString().c_str(),
                                                             background ? 1 : 0);
        if (!host || !g_browsers.count(host) || !host->is_popup_host || host->browser) return true;  // blocked
        host->is_popup_host = false;
        client = host->client;
        CraPageSettings(settings);
        windowInfo.SetAsChild(host->parent, host->FirstPlace());
        if (!host->visible) windowInfo.style &= ~static_cast<DWORD>(WS_VISIBLE);
        extra_info = DocumentStartInfo(extra_info);
        return false;  // CEF creates it in the host's place, with the opener kept
    }

    /// The page's DevTools, from cra_browser_show_dev_tools or Chromium's own Inspect: docked in
    /// the page's place (a child window under it, ApplyFrame), or in a window of their own once
    /// the user undocked them.
    void OnBeforeDevToolsPopup(CefRefPtr<CefBrowser> browser, CefWindowInfo &windowInfo, CefRefPtr<CefClient> &client,
                               CefBrowserSettings &settings, CefRefPtr<CefDictionaryValue> &extra_info,
                               bool *use_default_window) override {
        CEF_REQUIRE_UI_THREAD();
        CraBrowser *o = Live();
        if (!o) return;
        o->devtools_client = new DevToolsClient(o);
        client = o->devtools_client;
        o->devtools_hosted_docked = !g_devToolsUndocked;
        o->devtools_has_bounds = false;
        if (o->devtools_hosted_docked) {
            windowInfo.SetAsChild(o->parent, o->frame);
            if (!o->visible) windowInfo.style &= ~static_cast<DWORD>(WS_VISIBLE);
        } else {
            // Chrome's undocked DevTools: a normal window, 80% of the browser window's size.
            HWND root = GetAncestor(o->parent, GA_ROOT);
            RECT r{};
            if (!root || !GetWindowRect(root, &r)) r = RECT{100, 100, 1380, 920};
            double s = o->Scale();
            int ww = r.right - r.left, wh = r.bottom - r.top;
            int w = std::clamp(ww * 8 / 10, static_cast<int>(700 * s), static_cast<int>(1100 * s));
            int h = std::clamp(wh * 8 / 10, static_cast<int>(500 * s), static_cast<int>(800 * s));
            windowInfo.SetAsPopup(nullptr, "DevTools");
            windowInfo.bounds = CefRect(r.left + (ww - w) / 2 + static_cast<int>(40 * s),
                                        r.top + (wh - h) / 2 + static_cast<int>(20 * s), w, h);
        }
        *use_default_window = false;
    }

    // Display -------------------------------------------------------------

    void OnTitleChange(CefRefPtr<CefBrowser> browser, const CefString &title) override {
        CraBrowser *o = Live();
        if (!o) return;
        o->current_title = title.ToString();
        if (o->callbacks.title_changed) o->callbacks.title_changed(o->callbacks.context, o->current_title.c_str());
    }

    void OnAddressChange(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString &url) override {
        CraBrowser *o = Live();
        if (!o || !frame->IsMain()) return;
        o->current_url = url.ToString();
        if (o->callbacks.address_changed) o->callbacks.address_changed(o->callbacks.context, o->current_url.c_str());
    }

    void OnFaviconURLChange(CefRefPtr<CefBrowser> browser, const std::vector<CefString> &icon_urls) override {
        CraBrowser *o = Live();
        if (!o || icon_urls.empty() || !o->callbacks.favicon_loaded) return;
        // Prefer PNG/ICO-looking URLs over SVG, which CEF can't decode.
        CefString chosen = icon_urls.front();
        for (const auto &u : icon_urls) {
            if (u.ToString().find(".svg") == std::string::npos) {
                chosen = u;
                break;
            }
        }
        std::string chosenStr = chosen.ToString();
        if (chosenStr == o->favicon_downloaded) return;
        browser->GetHost()->DownloadImage(chosen, true, 64, false, new FaviconCallback(o, chosenStr));
    }

    void OnFullscreenModeChange(CefRefPtr<CefBrowser> browser, bool fullscreen) override {
        CraBrowser *o = Live();
        if (o) o->fullscreen = fullscreen;
        if (o && o->callbacks.fullscreen_changed) o->callbacks.fullscreen_changed(o->callbacks.context, fullscreen);
    }

    void OnStatusMessage(CefRefPtr<CefBrowser> browser, const CefString &value) override {
        CraBrowser *o = Live();
        if (o && o->callbacks.status_message_changed)
            o->callbacks.status_message_changed(o->callbacks.context, value.ToString().c_str());
    }

    void OnLoadingProgressChange(CefRefPtr<CefBrowser> browser, double progress) override {
        CraBrowser *o = Live();
        if (o && o->callbacks.progress_changed) o->callbacks.progress_changed(o->callbacks.context, progress);
    }

    void OnMediaAccessChange(CefRefPtr<CefBrowser> browser, bool has_video_access, bool has_audio_access) override {
        CraBrowser *o = Live();
        if (!o) return;
        bool capturing = has_video_access || has_audio_access;
        if (capturing == o->capturing_media) return;
        o->capturing_media = capturing;
        if (o->callbacks.media_capture_changed) o->callbacks.media_capture_changed(o->callbacks.context, capturing);
    }

    // The page probes' answers (kBackgroundProbe, kThemeProbe), from window.__craReport.
    bool OnProcessMessageReceived(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                                  CefProcessId source_process, CefRefPtr<CefProcessMessage> message) override {
        if (source_process != PID_RENDERER || message->GetName() != "Cra.report") return false;
        CefRefPtr<CefListValue> args = message->GetArgumentList();
        if (frame && frame->IsMain() && args->GetSize() == 2)
            Report(args->GetString(0).ToString(), args->GetString(1).ToString());
        return true;
    }

    // The same answers from a renderer without __craReport, through the console.
    bool OnConsoleMessage(CefRefPtr<CefBrowser> browser, cef_log_severity_t level, const CefString &message,
                          const CefString &source, int line) override {
        std::string m = message.ToString();
        for (const char *kind : {"bg", "theme"}) {
            std::string prefix = std::string("__cra_") + kind + ":";
            if (m.compare(0, prefix.size(), prefix) == 0) {
                Report(kind, m.substr(prefix.size()));
                return true;
            }
        }
        return false;
    }

    void Report(const std::string &kind, const std::string &value) {
        CraBrowser *o = Live();
        if (kind == "bg") {
            std::string hex = HexFromCSSColor(value);
            if (o && !hex.empty() && o->callbacks.background_color_reported)
                o->callbacks.background_color_reported(o->callbacks.context, hex.c_str());
        } else if (kind == "theme") {
            std::string hex = value == "none" ? "none" : HexFromCSSColor(value);
            if (o && o->callbacks.theme_color_reported) o->callbacks.theme_color_reported(o->callbacks.context, hex.c_str());
        }
    }

    // Load ----------------------------------------------------------------

    void OnLoadingStateChange(CefRefPtr<CefBrowser> browser, bool isLoading, bool canGoBack,
                              bool canGoForward) override {
        CraBrowser *o = Live();
        if (!o) return;
        if (canGoBack && OnlyBlankBehind(browser)) canGoBack = false;
        // A load that starts keeps the page committed: a new main-frame document clears it in OnBeforeBrowse, and
        // anything else (a frame of the page) is still the page that committed (the Mac's -pageLoadingChanged, #817).
        o->loading = isLoading;
        o->can_go_back = canGoBack;
        o->can_go_forward = canGoForward;
        if (o->callbacks.loading_changed)
            o->callbacks.loading_changed(o->callbacks.context, isLoading, canGoBack, canGoForward);
    }

    void OnLoadStart(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, TransitionType transition_type) override {
        CraBrowser *o = Live();
        if (!o || !frame->IsMain()) return;
        if (o->callbacks.background_color_reported) o->callbacks.background_color_reported(o->callbacks.context, "");
        DefaultWhiteBackground(browser);
        // The new document is there (CEF calls this once the navigation commits), as on the Mac's
        // didChangeCommittedLoad.
        std::string script = PageStartScript();
        if (!script.empty()) frame->ExecuteJavaScript(script, frame->GetURL(), 0);
        if (o->callbacks.apply_page_rules) o->callbacks.apply_page_rules(o->callbacks.context, frame->GetURL().ToString().c_str());
        if (o->audio_muted) CefPostTask(TID_UI, new KeepAudioMuted(o, o->serial));
        // The loading bar's and the slow-response notice's "waiting" ends at the commit.
        if (!o->committed) {
            o->committed = true;
            if (o->callbacks.committed_load_changed) o->callbacks.committed_load_changed(o->callbacks.context, 1);
        }
    }

    void OnLoadEnd(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, int httpStatusCode) override {
        if (!frame->IsMain()) return;
        CraBrowser *o = Live();
        if (!o) return;
        if (o->callbacks.load_finished)
            o->callbacks.load_finished(o->callbacks.context, frame->GetURL().ToString().c_str(), httpStatusCode);
        frame->ExecuteJavaScript(kThemeProbe, frame->GetURL(), 0);
        frame->ExecuteJavaScript(kBackgroundProbe, frame->GetURL(), 0);
    }

    void OnLoadError(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, ErrorCode errorCode,
                     const CefString &errorText, const CefString &failedUrl) override {
        if (!frame->IsMain() || errorCode == ERR_ABORTED) return;
        LOG(WARNING) << "Cra: loading failed: " << errorText.ToString() << " (" << static_cast<int>(errorCode) << ")";
    }

    // Request -------------------------------------------------------------

    /// Ad and tracker blocking (IO thread): a page's subresources while it's on. Navigations
    /// and downloads always load.
    CefRefPtr<CefResourceRequestHandler> GetResourceRequestHandler(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                                                                   CefRefPtr<CefRequest> request, bool is_navigation, bool is_download,
                                                                   const CefString &request_initiator,
                                                                   bool &disable_default_handling) override {
        if (is_download || is_navigation || !cra_blocker::Enabled().load(std::memory_order_relaxed)) return nullptr;
        return blocker_;
    }

    /// A link the user clicked in the page itself: Arc may open it in a Peek (another host's link
    /// from a pinned tab) instead of loading it here.
    bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request, bool user_gesture,
                        bool is_redirect) override {
        CraBrowser *o = Live();
        // A shared boost's link (CraCore SharedBoost) never loads or goes to Windows from here: Cra asks about it on a
        // click, in any frame, and a page that opens one by itself gets nothing.
        std::string target = request->GetURL().ToString();
        if (IsBoostLink(target)) {
            if (o && user_gesture && o->callbacks.opens_peek) o->callbacks.opens_peek(o->callbacks.context, target.c_str(), 0, 0);
            return true;
        }
        if (!o || !frame->IsMain()) return false;
        if (user_gesture && !is_redirect && o->callbacks.opens_peek) {
            cef_transition_type_t tt = request->GetTransitionType();
            if ((tt & TT_SOURCE_MASK) == TT_LINK && !(tt & TT_FORWARD_BACK_FLAG) &&
                o->callbacks.opens_peek(o->callbacks.context, request->GetURL().ToString().c_str(), 0, 0) != 0)
                return true;
        }
        // A new page, also one started while the last is still loading: it waits for its answer
        // again (the Mac's CraCEF counts the same way).
        o->navigating_url = request->GetURL().ToString();
        if (!is_redirect) {
            o->navigation_starts += 1;
            o->navigation_tick = GetTickCount64();
            // Said at every start: an answer still awaited is awaited anew, and the notice's ten seconds with it.
            o->committed = false;
            if (o->callbacks.committed_load_changed) o->callbacks.committed_load_changed(o->callbacks.context, 0);
        }
        return false;
    }

    bool OnOpenURLFromTab(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, const CefString &target_url,
                          WindowOpenDisposition target_disposition, bool user_gesture) override {
        CraBrowser *o = Live();
        // Ctrl+Alt-click: Chromium's split view, a pane beside this page as an Alt-click opens (#298),
        // where the page offers Open Link in Split View. The app opens it after this returns.
        if (o && user_gesture && target_disposition == CEF_WOD_NEW_SPLIT_VIEW && o->callbacks.link_menu_chosen
            && o->callbacks.link_menu_items && (o->callbacks.link_menu_items(o->callbacks.context) & 1)) {
            std::string url = target_url.ToString();
            if (url.rfind("http://", 0) == 0 || url.rfind("https://", 0) == 0) {
                o->callbacks.link_menu_chosen(o->callbacks.context, url.c_str(), 1);
                return true;
            }
        }
        // Shift-click (Chrome: a new window).
        if (o && user_gesture && target_disposition == CEF_WOD_NEW_WINDOW && o->callbacks.opens_peek &&
            o->callbacks.opens_peek(o->callbacks.context, target_url.ToString().c_str(), 1, 0))
            return true;
        if (!user_gesture && IsBoostLink(target_url.ToString())) return true;
        if (!o || !o->callbacks.new_tab_requested) return false;
        bool background = target_disposition == CEF_WOD_NEW_BACKGROUND_TAB;
        o->callbacks.new_tab_requested(o->callbacks.context, target_url.ToString().c_str(), background ? 1 : 0);
        return true;
    }

    void OnRenderProcessTerminated(CefRefPtr<CefBrowser> browser, TerminationStatus status, int error_code,
                                   const CefString &error_string) override {
        LOG(ERROR) << "Cra: a renderer ended (status " << static_cast<int>(status) << ", code " << error_code << ", "
                   << error_string.ToString() << ")";
        if (CraBrowser *o = Live()) {  // the crash page never draws a page's paint
            o->Uncover();
            o->EndCanvas();
            if (o->callbacks.renderer_terminated) o->callbacks.renderer_terminated(o->callbacks.context, error_code);
        }
    }

    // Keyboard ------------------------------------------------------------

    bool OnPreKeyEvent(CefRefPtr<CefBrowser> browser, const CefKeyEvent &event, CefEventHandle os_event,
                       bool *is_keyboard_shortcut) override {
        CraBrowser *o = Live();
        if (!o || event.type != KEYEVENT_RAWKEYDOWN || !o->callbacks.key_event) return false;
        CraKeyEvent e = KeyEventOf(event, os_event);
        return o->callbacks.key_event(o->callbacks.context, &e) != 0;
    }

    bool OnKeyEvent(CefRefPtr<CefBrowser> browser, const CefKeyEvent &event, CefEventHandle os_event) override {
        CraBrowser *o = Live();
        if (!o || event.type != KEYEVENT_RAWKEYDOWN || !o->callbacks.unhandled_key_event) return false;
        CraKeyEvent e = KeyEventOf(event, os_event);
        return o->callbacks.unhandled_key_event(o->callbacks.context, &e) != 0;
    }

    // Chrome commands -----------------------------------------------------

    /// Chrome's own tab and window commands stop here (IsBlockedChromeCommand). Find, print, zoom,
    /// DevTools and the edit commands keep Chrome's behaviour.
    bool OnChromeCommand(CefRefPtr<CefBrowser> browser, int command_id, cef_window_open_disposition_t disposition) override {
        static const int sourceID = cef_id_for_command_id_name("IDC_VIEW_SOURCE");
        if (sourceID > 0 && command_id == sourceID) {
            cra_browser_view_source(Live());
            return true;
        }
        return IsBlockedChromeCommand(command_id);
    }

    // Downloads -----------------------------------------------------------

    // Chromium makes an Alt-clicked link a download of it; Arc opens it in Split View (#298).
    // The click that asked is the last one in this page, a moment ago; it counts for one pane.
    bool CanDownload(CefRefPtr<CefBrowser> browser, const CefString &url, const CefString &request_method) override {
        CraBrowser *o = Live();
        if (!o || !o->callbacks.download_opens_split) return true;
        double age = o->last_press_tick ? (GetTickCount64() - o->last_press_tick) / 1000.0 : -1;
        if (!o->callbacks.download_opens_split(o->callbacks.context, url.ToString().c_str(), o->last_press_keys, age)) return true;
        o->last_press_tick = 0;
        return false;
    }

    bool OnBeforeDownload(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDownloadItem> download_item,
                          const CefString &suggested_name, CefRefPtr<CefBeforeDownloadCallback> callback) override {
        std::wstring name = suggested_name.ToWString();
        if (name.empty()) name = L"download";
        bool ask = false;
        std::wstring dir = DownloadFolderFor(ProfileFolderName(browser), &ask);
        if (dir.empty()) {
            callback->Continue(CefString(), true);  // Chromium's own Save As dialog
            return true;
        }
        size_t dot = name.find_last_of(L'.');
        std::wstring base = dot == std::wstring::npos || dot == 0 ? name : name.substr(0, dot);
        std::wstring ext = dot == std::wstring::npos || dot == 0 ? L"" : name.substr(dot);
        std::wstring path = dir + L"\\" + name;
        for (int n = 1; GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES; n++) {
            path = dir + L"\\" + base + L" (" + std::to_wstring(n) + L")" + ext;
        }
        // Ask Where to Save Each File: Windows' Save dialog, starting at that name in that folder.
        callback->Continue(CefString(path), ask);
        return true;
    }

    void OnDownloadUpdated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDownloadItem> item,
                           CefRefPtr<CefDownloadItemCallback> callback) override {
        // Kept while it runs, for its row's Pause, Resume and Cancel (cra_cef_control_download).
        if (item->IsInProgress()) g_downloadCallbacks[item->GetId()] = callback;
        else g_downloadCallbacks.erase(item->GetId());
        CraBrowser *o = Live();
        if (!o || !o->callbacks.download_updated) return;
        std::string url = item->GetURL().ToString(), path = item->GetFullPath().ToString(),
                    name = item->GetSuggestedFileName().ToString();
        CraDownloadInfo info{};
        info.identifier = item->GetId();
        info.url = url.c_str();
        info.full_path = path.c_str();
        info.suggested_name = name.c_str();
        info.received_bytes = item->GetReceivedBytes();
        info.total_bytes = item->GetTotalBytes();
        info.percent = item->GetPercentComplete();
        info.state = item->IsComplete()      ? CraDownloadStateComplete
                     : item->IsCanceled()    ? CraDownloadStateCancelled
                     : item->IsInterrupted() ? CraDownloadStateInterrupted
                                             : CraDownloadStateInProgress;
        info.paused = item->IsInProgress() && item->IsPaused() ? 1 : 0;
        o->callbacks.download_updated(o->callbacks.context, &info);
    }

    // Focus ---------------------------------------------------------------

    void OnGotFocus(CefRefPtr<CefBrowser> browser) override {
        CraBrowser *o = Live();
        if (o && o->callbacks.focus_received) o->callbacks.focus_received(o->callbacks.context);
    }

    // Permissions ---------------------------------------------------------

    bool OnRequestMediaAccessPermission(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                                        const CefString &requesting_origin, uint32_t requested_permissions,
                                        CefRefPtr<CefMediaAccessCallback> callback) override {
        CraBrowser *o = Live();
        if (!o || !o->callbacks.permission_requested) return false;
        // Chrome-style pages use Chrome's permission flow (OnShowPermissionPrompt).
        if (browser->GetHost()->GetRuntimeStyle() == CEF_RUNTIME_STYLE_CHROME) return false;
        uint32_t kinds = 0;
        if (requested_permissions &
            (CEF_MEDIA_PERMISSION_DEVICE_VIDEO_CAPTURE | CEF_MEDIA_PERMISSION_DESKTOP_VIDEO_CAPTURE))
            kinds |= CraPermissionCamera;
        if (requested_permissions &
            (CEF_MEDIA_PERMISSION_DEVICE_AUDIO_CAPTURE | CEF_MEDIA_PERMISSION_DESKTOP_AUDIO_CAPTURE))
            kinds |= CraPermissionMicrophone;
        uint64_t id = o->next_permission_id++;
        o->media_callbacks[id] = {callback, requested_permissions};
        o->callbacks.permission_requested(o->callbacks.context, id, requesting_origin.ToString().c_str(), kinds);
        return true;
    }

    bool OnShowPermissionPrompt(CefRefPtr<CefBrowser> browser, uint64_t prompt_id, const CefString &requesting_origin,
                                uint32_t requested_permissions,
                                CefRefPtr<CefPermissionPromptCallback> callback) override {
        CraBrowser *o = Live();
        if (!o || !o->callbacks.permission_requested) return false;
        // A page's <usermedia> or <permission> element (Meet's "Use microphone and camera") can
        // ask again for the requests just allowed, from inside Continue. Those are decided, and
        // a second answer hits a CHECK in Chromium (#111 on the Mac): close this one the way
        // Chrome's close button does. CEF runs this Continue after we return.
        if (answering_prompt_) {
            callback->Continue(CEF_PERMISSION_RESULT_DISMISS);
            return true;
        }
        uint64_t id = o->next_permission_id++;
        o->prompt_callbacks[id] = callback;
        o->callbacks.permission_requested(o->callbacks.context, id, requesting_origin.ToString().c_str(),
                                          PermissionKinds(requested_permissions));
        return true;
    }

    /// True while a prompt's answer runs (UI thread only); cra_browser_answer_permission sets it.
    static inline bool answering_prompt_ = false;

    // Find ----------------------------------------------------------------

    void OnFindResult(CefRefPtr<CefBrowser> browser, int identifier, int count, const CefRect &selectionRect,
                      int activeMatchOrdinal, bool finalUpdate) override {
        CraBrowser *o = Live();
        if (o && o->callbacks.find_result) o->callbacks.find_result(o->callbacks.context, count, activeMatchOrdinal);
    }

private:
    /// The owner, unless it asked to close: then only `closed` still fires.
    CraBrowser *Live() const { return owner_ && !owner_->close_requested ? owner_ : nullptr; }

    CraBrowser *owner_;
    CefRefPtr<CefResourceRequestHandler> blocker_ = new ContentBlockingHandler();
    IMPLEMENT_REFCOUNTING(CraClient);
};

// Browsers Chromium makes through its own UI rather than through Cra: an extension's options
// page opened from chrome://extensions, its chrome.tabs.create or chrome.windows.create, or the
// welcome page an extension opens once it is installed. CEF gives them GetDefaultClient();
// without one they appear in a stock Chrome window with a tab strip and an omnibox (PC
// experiment, 12 Nov 2026: one opened after every Web Store install). Cra takes the page as one
// of its own tabs and closes Chrome's browser, whose window it hides first (StrayBrowserClient
// in CraCEF.mm). Popup-type windows (windows.create({type: "popup"})) go the same way for now:
// Windows can't tell them from tabbed ones as the Mac does.
/// --load-extension's value (cra_cef_set_extension_folders), UTF-8.
std::string g_extensionFolders;

void *g_strayPageContext = nullptr;
CraStrayPageHandler g_strayPageHandler = nullptr;

/// The Chromium profile folder a browser runs in: "Profile <id>" for a named one, else "Default".
std::string ProfileFolderName(CefRefPtr<CefBrowser> browser) {
    CefRefPtr<CefRequestContext> context = browser->GetHost()->GetRequestContext();
    std::wstring path = context ? context->GetCachePath().ToWString() : std::wstring();
    while (!path.empty() && (path.back() == L'\\' || path.back() == L'/')) path.pop_back();
    size_t slash = path.find_last_of(L"\\/");
    std::wstring name = slash == std::wstring::npos ? path : path.substr(slash + 1);
    if (name.rfind(L"Profile ", 0) != 0) return "Default";
    return CefString(name).ToString();
}

class DeliverStrayPage : public CefTask {
public:
    DeliverStrayPage(std::string url, std::string profile) : url_(std::move(url)), profile_(std::move(profile)) {}
    void Execute() override {
        if (g_strayPageHandler && !g_quitting) g_strayPageHandler(g_strayPageContext, url_.c_str(), profile_.c_str());
    }
private:
    std::string url_, profile_;
    IMPLEMENT_REFCOUNTING(DeliverStrayPage);
};

class StrayBrowserClient : public CefClient, public CefLifeSpanHandler, public CefRequestHandler {
public:
    CefRefPtr<CefLifeSpanHandler> GetLifeSpanHandler() override { return this; }
    CefRefPtr<CefRequestHandler> GetRequestHandler() override { return this; }

    void OnAfterCreated(CefRefPtr<CefBrowser> browser) override { browsers_[browser->GetIdentifier()] = browser; }
    void OnBeforeClose(CefRefPtr<CefBrowser> browser) override { browsers_.erase(browser->GetIdentifier()); }

    bool OnBeforeBrowse(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame, CefRefPtr<CefRequest> request,
                        bool user_gesture, bool is_redirect) override {
        if (!g_strayPageHandler || !frame->IsMain()) return false;
        std::string url = request->GetURL().ToString();
        // A blank start (the page comes next), and DevTools Chromium opens in a window of their own.
        if (url.empty() || url == "about:blank" || url.rfind("devtools://", 0) == 0) return false;
        Hide(browser);
        // Chrome's own empty tab (the window it opens after a Web Store install): nobody asked
        // for it, so it is closed, not turned into a tab. Not at once: stock Chromium opens it
        // to show its "extension added" dialog and, once the install settles, reads that
        // window's active tab without checking it's still there, which crashed Cra 4 to 8 s
        // after Add to Chrome when the window was already gone (PC test of PR #39; the Mac's
        // extension-install-ui-null-tab.patch fixes the same read in Cra's own CEF build).
        // Hidden, it waits out the install; Chromium shows it once its tab is in, and the dialog
        // is a window of its own, so both are hidden again until it goes.
        if (url.rfind("chrome://newtab", 0) == 0 || url.rfind("chrome://new-tab-page", 0) == 0) {
            CefPostDelayedTask(TID_UI, new KeepHidden(this, browser->GetIdentifier(), kInstallWindowTicks), kTickMs);
            return true;
        }
        CefPostTask(TID_UI, new DeliverStrayPage(url, ProfileFolderName(browser)));
        browser->GetHost()->CloseBrowser(true);
        return true;
    }

    /// The hidden post-install window stays 15 s, past the install's dialog, and is hidden again
    /// every quarter second until then.
    static constexpr int64_t kTickMs = 250;
    static constexpr int kInstallWindowTicks = 60;

    /// Chrome's window and the windows it owns (its dialogs), unseen: see-through as well as
    /// hidden, so a Show() between two ticks shows nothing.
    static void Hide(CefRefPtr<CefBrowser> browser) {
        HWND page = browser->GetHost()->GetWindowHandle();
        HWND top = page ? GetAncestor(page, GA_ROOT) : nullptr;
        if (!top) return;
        HideWindow(top);
        EnumWindows([](HWND window, LPARAM owner) -> BOOL {
            if (GetWindow(window, GW_OWNER) == reinterpret_cast<HWND>(owner)) HideWindow(window);
            return TRUE;
        }, reinterpret_cast<LPARAM>(top));
    }

    static void HideWindow(HWND window) {
        LONG_PTR style = GetWindowLongPtrW(window, GWL_EXSTYLE);
        if (!(style & WS_EX_LAYERED) || !(style & WS_EX_TOOLWINDOW)) {
            SetWindowLongPtrW(window, GWL_EXSTYLE, (style | WS_EX_LAYERED | WS_EX_TOOLWINDOW) & ~WS_EX_APPWINDOW);
            SetLayeredWindowAttributes(window, 0, 0, LWA_ALPHA);
        }
        if (IsWindowVisible(window)) ShowWindow(window, SW_HIDE);
    }

    /// One tick for a hidden post-install window: hide it again, or close it when its time is
    /// up. Nothing once it has gone (quitting closes them all).
    void Tick(int identifier, int ticksLeft) {
        auto found = browsers_.find(identifier);
        if (found == browsers_.end() || g_quitting) return;
        if (ticksLeft <= 0) {
            found->second->GetHost()->CloseBrowser(true);
            return;
        }
        Hide(found->second);
        CefPostDelayedTask(TID_UI, new KeepHidden(this, identifier, ticksLeft - 1), kTickMs);
    }

    /// Quitting: whatever Chromium still has open goes.
    void CloseAll() {
        for (auto &entry : browsers_) entry.second->GetHost()->CloseBrowser(true);
    }
    size_t Count() const { return browsers_.size(); }

private:
    class KeepHidden : public CefTask {
    public:
        KeepHidden(CefRefPtr<StrayBrowserClient> client, int identifier, int ticksLeft)
            : client_(client), identifier_(identifier), ticksLeft_(ticksLeft) {}
        void Execute() override { client_->Tick(identifier_, ticksLeft_); }
    private:
        CefRefPtr<StrayBrowserClient> client_;
        int identifier_, ticksLeft_;
        IMPLEMENT_REFCOUNTING(KeepHidden);
    };

    std::map<int, CefRefPtr<CefBrowser>> browsers_;
    IMPLEMENT_REFCOUNTING(StrayBrowserClient);
};

CefRefPtr<StrayBrowserClient> g_strayClient;

class CraApp : public CefApp, public CefBrowserProcessHandler {
public:
    CefRefPtr<CefBrowserProcessHandler> GetBrowserProcessHandler() override { return this; }

    CefRefPtr<CefClient> GetDefaultClient() override {
        if (!g_strayClient) g_strayClient = new StrayBrowserClient();
        return g_strayClient;
    }

    void OnBeforeCommandLineProcessing(const CefString &process_type, CefRefPtr<CefCommandLine> command_line) override {
        if (!process_type.empty()) return;
        // Cra's windows are its own; Chrome must not open, restore or reopen any.
        command_line->AppendSwitch("no-startup-window");
        command_line->AppendSwitch("disable-session-crashed-bubble");
        command_line->AppendSwitch("hide-crash-restore-bubble");
        command_line->AppendSwitch("no-first-run");
        // The global request context, which Default spaces use, is Chrome's startup profile.
        // Otherwise Local State's profile.last_used can select a named profile after relaunch,
        // so Default pages load in that profile instead (#81, as in CraCEF.mm).
        command_line->AppendSwitchWithValue("profile-directory", "Default");
        command_line->AppendSwitchWithValue("autoplay-policy", "document-user-activation-required");
        // Hidden tabs keep their last frame (~15 MB of GPU memory each) for an instant switch back.
        // Chromium keeps 5 and doubles that when memory is plentiful; Cra keeps 5, the tabs freezing
        // leaves running (HiddenFrameRelease.savedFrames, CraCEF.mm). A hidden page here gets
        // WasHidden, so Chromium evicts past that cap itself: no window has to draw to let go.
        // Then Google services Cra never offers, which still set themselves up in the browser process
        // (and some fetch from Google): optimization hints and their models, AI history search,
        // Gemini in Chrome, Lens. The same list as CraCEF.mm's.
        std::string disabled = command_line->GetSwitchValue("disable-features");
        command_line->AppendSwitchWithValue("disable-features", (disabled.empty() ? "" : disabled + ",") +
            "ScalableFrameEviction,"
            "OptimizationHints,PreloadingHeuristicsMLModel,HistoryEmbeddings,Glic,LensOverlay");
        // --load-extension loads after the first pages start loading. The first extension with
        // webRequest or declarativeNetRequest (an ad blocker) makes Chromium reset the profile's
        // URL loader factories, which strands a navigation already in flight: the tab stays blank
        // and loading for good. Proxying from the start leaves nothing to reset (CraCEF.mm).
        std::string enabled = command_line->GetSwitchValue("enable-features");
        command_line->AppendSwitchWithValue("enable-features", (enabled.empty() ? "" : enabled + ",") + "ForceWebRequestProxyForTest");
        // Cra's own unpacked extensions, one folder each (cra_cef_set_extension_folders).
        if (!g_extensionFolders.empty()) command_line->AppendSwitchWithValue("load-extension", g_extensionFolders);
    }

    void OnContextInitialized() override {
        CEF_REQUIRE_UI_THREAD();
        g_contextInitialized = true;
        ApplyProfilePreferences(CefRequestContext::GetGlobalContext());
        ObserveExtensionSettings(CefRequestContext::GetGlobalContext());
        std::vector<CraBrowser *> pending;
        pending.swap(g_pendingCreation);
        for (CraBrowser *b : pending) {
            if (g_browsers.count(b)) b->Create();
        }
    }

    // Another Cra launch (a link from another app). Chromium's process singleton hands its
    // command line to us; without this CEF opens a stock Chrome window.
    bool OnAlreadyRunningAppRelaunch(CefRefPtr<CefCommandLine> command_line,
                                     const CefString &current_directory) override {
        CEF_REQUIRE_UI_THREAD();
        // Every argument (not switches): which are links is CraCore's call (ExternalLink), which
        // also turns an .html file's path into a file:// URL.
        std::vector<CefString> args;
        command_line->GetArguments(args);
        std::vector<std::string> strings;
        for (const auto &a : args) strings.push_back(a.ToString());
        std::vector<const char *> pointers;
        for (const auto &u : strings) pointers.push_back(u.c_str());
        if (g_relaunchHandler) g_relaunchHandler(g_relaunchContext, pointers.data(), pointers.size());
        return true;
    }

    void OnScheduleMessagePumpWork(int64_t delay_ms) override { ScheduleWork(delay_ms); }

private:
    IMPLEMENT_REFCOUNTING(CraApp);
};

/// window.__craReport(kind, value): hands a page probe's answer to the browser process.
class CraReportHandler : public CefV8Handler {
public:
    bool Execute(const CefString &name, CefRefPtr<CefV8Value> object, const CefV8ValueList &arguments,
                 CefRefPtr<CefV8Value> &retval, CefString &exception) override {
        if (arguments.size() != 2 || !arguments[0]->IsString() || !arguments[1]->IsString()) return true;
        CefRefPtr<CefV8Context> context = CefV8Context::GetCurrentContext();
        CefRefPtr<CefFrame> frame = context ? context->GetFrame() : nullptr;
        if (!frame || !frame->IsMain()) return true;
        CefRefPtr<CefProcessMessage> message = CefProcessMessage::Create("Cra.report");
        CefRefPtr<CefListValue> args = message->GetArgumentList();
        args->SetString(0, arguments[0]->GetStringValue());
        args->SetString(1, arguments[1]->GetStringValue());
        frame->SendProcessMessage(PID_BROWSER, message);
        return true;
    }

private:
    IMPLEMENT_REFCOUNTING(CraReportHandler);
};

/// The renderer side, in CraHelper's processes: a channel for the page probes that DevTools'
/// Console doesn't show (console messages, even at Verbose, would).
class CraRendererApp : public CefApp, public CefRenderProcessHandler {
public:
    CefRefPtr<CefRenderProcessHandler> GetRenderProcessHandler() override { return this; }

    void OnBrowserCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefDictionaryValue> extra_info) override {
        auto &entry = document_scripts_[browser->GetIdentifier()];
        ++entry.count;
        if (extra_info && extra_info->HasKey(kDocumentStartScriptKey))
            entry.shared = extra_info->GetString(kDocumentStartScriptKey).ToString();
        if (extra_info && extra_info->HasKey(kBrowserStartScriptKey))
            entry.own = extra_info->GetString(kBrowserStartScriptKey).ToString();
    }

    void OnBrowserDestroyed(CefRefPtr<CefBrowser> browser) override {
        auto it = document_scripts_.find(browser->GetIdentifier());
        if (it != document_scripts_.end() && --it->second.count == 0) document_scripts_.erase(it);
    }

    void OnContextCreated(CefRefPtr<CefBrowser> browser, CefRefPtr<CefFrame> frame,
                          CefRefPtr<CefV8Context> context) override {
        if (!frame->IsMain()) return;
        CefRefPtr<CefV8Value> report = CefV8Value::CreateFunction("__craReport", new CraReportHandler());
        context->GetGlobal()->SetValue("__craReport", report,
                                       static_cast<cef_v8_propertyattribute_t>(V8_PROPERTY_ATTRIBUTE_READONLY |
                                                                               V8_PROPERTY_ATTRIBUTE_DONTENUM |
                                                                               V8_PROPERTY_ATTRIBUTE_DONTDELETE));
        auto script = document_scripts_.find(browser->GetIdentifier());
        if (script == document_scripts_.end()) return;
        for (const std::string *source : {&script->second.shared, &script->second.own}) {
            if (source->empty()) continue;
            CefRefPtr<CefV8Value> result;
            CefRefPtr<CefV8Exception> exception;
            if (!context->Eval(*source, "", 0, result, exception))
                LOG(WARNING) << "Cra: a document-start script could not initialize";
        }
    }

private:
    // Cross-origin replacement can create the new browser before destroying the old one with
    // the same id. The count keeps that destruction from deleting the new context's recorder.
    struct DocumentScripts {
        size_t count = 0;
        std::string shared;  // cra_cef_set_document_start_script
        std::string own;     // cra_browser_create_with_start_script
    };
    std::map<int, DocumentScripts> document_scripts_;
    IMPLEMENT_REFCOUNTING(CraRendererApp);
};

}  // namespace

void CraBrowser::Create() {
    CefWindowInfo info;
    info.SetAsChild(parent, FirstPlace());
    // Hidden before Chromium made it (a tab left at once, as when a window opens for a Little
    // Window's page): created hidden, or it showed over the page picked (PC test).
    if (!visible) info.style &= ~static_cast<DWORD>(WS_VISIBLE);
    CefBrowserSettings settings;
    CraPageSettings(settings);
    CefRefPtr<CefDictionaryValue> extra = DocumentStartInfo();
    if (!start_script.empty()) extra->SetString(kBrowserStartScriptKey, start_script);
    CefBrowserHost::CreateBrowser(info, client, pending_url.empty() ? "about:blank" : pending_url, settings, extra,
                                  incognito ? IncognitoContext() : ProfileContext(profile_path));
}

/// Chromium is done with the page (or never had one): tell Swift, then free it.
void CraBrowser::Finish() {
    if (!g_browsers.erase(this)) return;
    std::erase(g_pendingCreation, this);
    client->Detach();
    DestroyDevToolsHandle();
    Uncover();
    EndCanvas();
    if (devtools_client) devtools_client->Detach();
    devtools_client = nullptr;
    devtools_browser = nullptr;
    for (auto &[id, cb] : prompt_callbacks) cb->Continue(CEF_PERMISSION_RESULT_DISMISS);
    for (auto &[id, pair] : media_callbacks) pair.first->Cancel();
    prompt_callbacks.clear();
    media_callbacks.clear();
    devtools_registration = nullptr;
    if (devtools) devtools->FailAll();
    if (callbacks.closed) callbacks.closed(callbacks.context);
    delete this;
}

// MARK: - DevTools handle

namespace {

const wchar_t *kDevToolsHandleClass = L"CraDevToolsHandle";

/// The grey at `t` across the strip, from stops that may share a location (a hard edge).
double HandleGrey(const std::vector<std::pair<double, double>> &stops, double t) {
    if (stops.empty()) return 0.5;
    if (t <= stops.front().first) return stops.front().second;
    for (size_t i = 1; i < stops.size(); ++i) {
        if (t < stops[i].first) {
            const auto &a = stops[i - 1], &b = stops[i];
            double span = b.first - a.first;
            return span <= 0 ? b.second : a.second + (b.second - a.second) * (t - a.first) / span;
        }
    }
    return stops.back().second;
}

CraBrowser *HandleOwner(HWND hwnd) {
    auto *o = reinterpret_cast<CraBrowser *>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    return o && g_browsers.count(o) ? o : nullptr;
}

/// The drag so far, in DIPs from the press.
void HandleDrag(CraBrowser *o, int phase) {
    POINT p{};
    GetCursorPos(&p);
    double s = o->Scale();
    if (o->callbacks.dev_tools_handle_drag) {
        o->callbacks.dev_tools_handle_drag(o->callbacks.context, phase, (p.x - o->handle_press.x) / s, (p.y - o->handle_press.y) / s);
    }
}

LRESULT CALLBACK DevToolsHandleProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    CraBrowser *o = HandleOwner(hwnd);
    switch (msg) {
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(hwnd, &ps);
        RECT rc;
        GetClientRect(hwnd, &rc);
        int w = rc.right, h = rc.bottom;
        if (o && w > 0 && h > 0) {
            int side = o->devtools_handle_side;
            bool across_x = side == 1 || side == 2;
            double r = o->handle_dot * o->Scale() / 2, cx = w / 2.0, cy = h / 2.0;
            std::vector<uint32_t> px(static_cast<size_t>(w) * h);
            for (int y = 0; y < h; ++y) {
                for (int x = 0; x < w; ++x) {
                    // From the page's side (0) to DevTools' (1).
                    double t = across_x ? (x + 0.5) / w : (y + 0.5) / h;
                    if (side == 2 || side == 4) t = 1 - t;
                    double grey = HandleGrey(o->handle_stops, t);
                    double d = std::sqrt((x + 0.5 - cx) * (x + 0.5 - cx) + (y + 0.5 - cy) * (y + 0.5 - cy));
                    double cover = std::clamp(r + 0.5 - d, 0.0, 1.0);
                    grey += (o->handle_dot_white - grey) * o->handle_dot_alpha * cover;
                    auto v = static_cast<uint32_t>(std::clamp(grey, 0.0, 1.0) * 255 + 0.5);
                    px[static_cast<size_t>(y) * w + x] = (v << 16) | (v << 8) | v;
                }
            }
            BITMAPINFO bi{};
            bi.bmiHeader.biSize = sizeof(bi.bmiHeader);
            bi.bmiHeader.biWidth = w;
            bi.bmiHeader.biHeight = -h;  // top down
            bi.bmiHeader.biPlanes = 1;
            bi.bmiHeader.biBitCount = 32;
            bi.bmiHeader.biCompression = BI_RGB;
            SetDIBitsToDevice(dc, 0, 0, w, h, 0, 0, 0, h, px.data(), &bi, DIB_RGB_COLORS);
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_SETCURSOR:
        if (o && LOWORD(lp) == HTCLIENT) {
            bool across_x = o->devtools_handle_side == 1 || o->devtools_handle_side == 2;
            SetCursor(LoadCursorW(nullptr, across_x ? IDC_SIZEWE : IDC_SIZENS));
            return TRUE;
        }
        break;
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    case WM_LBUTTONDOWN:
        if (!o) return 0;
        SetCapture(hwnd);
        GetCursorPos(&o->handle_press);
        o->handle_dragging = true;
        HandleDrag(o, 0);
        return 0;
    case WM_MOUSEMOVE:
        if (o && o->handle_dragging && GetCapture() == hwnd) HandleDrag(o, 1);
        return 0;
    case WM_LBUTTONUP:
        if (o && o->handle_dragging) {
            o->handle_dragging = false;
            HandleDrag(o, 2);
        }
        if (GetCapture() == hwnd) ReleaseCapture();
        return 0;
    case WM_CAPTURECHANGED:
        if (o && o->handle_dragging) {
            o->handle_dragging = false;
            HandleDrag(o, 2);
        }
        return 0;
    }
    return DefWindowProcW(hwnd, msg, wp, lp);
}

HWND CreateDevToolsHandle(CraBrowser *owner, HWND parent) {
    static bool registered = false;
    if (!registered) {
        WNDCLASSEXW c{};
        c.cbSize = sizeof(c);
        c.lpfnWndProc = DevToolsHandleProc;
        c.hInstance = GetModuleHandleW(nullptr);
        c.lpszClassName = kDevToolsHandleClass;
        c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
        registered = RegisterClassExW(&c) != 0;
    }
    HWND h = CreateWindowExW(WS_EX_NOPARENTNOTIFY, kDevToolsHandleClass, L"", WS_CHILD | WS_CLIPSIBLINGS, 0, 0, 0, 0, parent,
                             nullptr, GetModuleHandleW(nullptr), nullptr);
    if (h) SetWindowLongPtrW(h, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(owner));
    return h;
}

}  // namespace

HWND CraBrowser::PlaceDevToolsHandle(int side, const CefRect &strip, HWND page, UINT flags) {
    bool changed = side != devtools_handle_side;
    devtools_handle_side = side;
    if (!side) {
        if (devtools_handle && IsWindow(devtools_handle)) ShowWindow(devtools_handle, SW_HIDE);
        handle_dragging = false;
        return page;
    }
    if (!devtools_handle || !IsWindow(devtools_handle)) {
        devtools_handle = CreateDevToolsHandle(this, parent);
        if (!devtools_handle) return page;
    } else if (GetParent(devtools_handle) != parent) {
        SetParent(devtools_handle, parent);
    }
    SetWindowPos(devtools_handle, page, strip.x, strip.y, strip.width, strip.height, flags);
    if (changed) InvalidateRect(devtools_handle, nullptr, FALSE);
    return devtools_handle;
}

// MARK: - C surface: runtime

extern "C" int cra_cef_execute_process(void) {
    CefMainArgs main_args(GetModuleHandleW(nullptr));
    CefRefPtr<CefApp> app = new CraRendererApp();
    return CefExecuteProcess(main_args, app, nullptr);
}

namespace {

/// A press of the mouse in a page reports it as focused (focus_received), whatever Chromium
/// thinks of its focus. Chromium reports focus only when its view gains it, and a page that
/// focused itself once (a new split pane, which the app then gave the keyboard back from) keeps
/// that view focused inside its own window: the first click into it changed nothing Chromium
/// tracks, so the window never heard of it. Chromium's windows are on this thread (no
/// multi-threaded message loop), so a thread hook sees their mouse messages.
HHOOK g_clickHook = nullptr;

/// Arc's "Allow window dragging from the top of webpages" (PageTopDrag in CraCore): how far into a
/// page from its top a press can move the window, and how much of its right edge stays out for
/// the scrollbar, in DIPs. A band of 0 turns it off.
double g_pageTopDragBand = 0;
double g_pageTopDragTrailingInset = 0;

/// A press in a page's top band, waiting to see whether the pointer moves far enough to be a drag.
struct PageTopPress {
    HWND target = nullptr;  // the window Chromium got the press in
    HWND root = nullptr;    // the Cra window that moves
    POINT start = {};       // screen pixels
};
PageTopPress g_pageTopPress;
DWORD g_lastPageTopPressTime = 0;
POINT g_lastPageTopPressPoint = {};

/// Whether a left press at `screen` in `page` (the page's own window) can start a window drag:
/// a single plain press in the band, over the ordinary arrow (Chromium shows another pointer over
/// links, text and controls), in a window of its own (not the Peek's card, which its bar moves).
bool PressHoldsForWindowDrag(HWND page, POINT screen) {
    if (g_pageTopDragBand <= 0) return false;
    if (GetKeyState(VK_SHIFT) < 0 || GetKeyState(VK_CONTROL) < 0 || GetKeyState(VK_MENU) < 0) return false;
    if (GetCursor() != LoadCursorW(nullptr, IDC_ARROW)) return false;
    HWND root = GetAncestor(page, GA_ROOT);
    if (!root || GetWindow(root, GW_OWNER)) return false;
    // The second press of a double click selects or zooms in the page, as without the band.
    DWORD now = GetMessageTime();
    bool second = now - g_lastPageTopPressTime <= GetDoubleClickTime()
        && abs(screen.x - g_lastPageTopPressPoint.x) <= GetSystemMetrics(SM_CXDOUBLECLK) / 2
        && abs(screen.y - g_lastPageTopPressPoint.y) <= GetSystemMetrics(SM_CYDOUBLECLK) / 2;
    g_lastPageTopPressTime = second ? 0 : now;
    g_lastPageTopPressPoint = screen;
    if (second) return false;
    RECT rect;
    if (!GetWindowRect(page, &rect)) return false;
    double scale = GetDpiForWindow(page) / 96.0;
    if (scale <= 0) scale = 1;
    double depth = (screen.y - rect.top) / scale;
    double fromRight = (rect.right - screen.x) / scale;
    return depth >= 0 && depth < g_pageTopDragBand && fromRight > g_pageTopDragTrailingInset;
}

/// The pointer moved with the button held: past Windows' drag distance, the window moves. The page
/// gets the release where the pointer is (Arc's page gets it too), then Windows' own move loop
/// takes the drag, as from the title bar.
void FollowPageTopPress(POINT screen, bool buttonDown) {
    if (!g_pageTopPress.root) return;
    if (!buttonDown) {
        g_pageTopPress = {};
        return;
    }
    if (abs(screen.x - g_pageTopPress.start.x) < GetSystemMetrics(SM_CXDRAG)
        && abs(screen.y - g_pageTopPress.start.y) < GetSystemMetrics(SM_CYDRAG)) return;
    PageTopPress press = g_pageTopPress;
    g_pageTopPress = {};
    if (!IsWindow(press.root)) return;
    POINT client = screen;
    if (IsWindow(press.target) && ScreenToClient(press.target, &client)) {
        SendMessageW(press.target, WM_LBUTTONUP, 0, MAKELPARAM(client.x, client.y));
    }
    ReleaseCapture();
    PostMessageW(press.root, WM_NCLBUTTONDOWN, HTCAPTION, MAKELPARAM(screen.x, screen.y));
}

LRESULT CALLBACK ClickHook(int code, WPARAM wParam, LPARAM lParam) {
    if (code == HC_ACTION && wParam == WM_MOUSEMOVE && g_pageTopPress.root) {
        auto *mouse = reinterpret_cast<MOUSEHOOKSTRUCT *>(lParam);
        if (mouse) FollowPageTopPress(mouse->pt, GetKeyState(VK_LBUTTON) < 0);
    } else if (code == HC_ACTION && wParam == WM_LBUTTONUP) {
        g_pageTopPress = {};
    }
    if (code == HC_ACTION && (wParam == WM_LBUTTONDOWN || wParam == WM_RBUTTONDOWN || wParam == WM_MBUTTONDOWN)) {
        auto *mouse = reinterpret_cast<MOUSEHOOKSTRUCT *>(lParam);
        HWND target = mouse ? mouse->hwnd : nullptr;
        CraBrowser *clicked = nullptr;
        for (CraBrowser *b : g_browsers) {
            if (!target || b->close_requested || !b->browser || !b->visible || !b->callbacks.focus_received) continue;
            HWND page = b->browser->GetHost()->GetWindowHandle();
            if (page && (page == target || IsChild(page, target))) {
                clicked = b;
                break;
            }
        }
        g_pageTopPress = {};
        // An Alt-click's download asks a moment later whether it is a split instead (#298); a Peek's
        // or a Little Window's tab, window or download asks what its click's keys meant (#1771). A
        // middle press counts too, with its own bit: a middle-clicked link is a tab behind.
        if (wParam == WM_LBUTTONDOWN || wParam == WM_MBUTTONDOWN) {
            for (CraBrowser *b : g_browsers) b->last_press_tick = 0;
            if (clicked) {
                clicked->last_press_tick = GetTickCount64();
                clicked->last_press_keys = (GetKeyState(VK_SHIFT) < 0 ? 1 : 0) | (GetKeyState(VK_CONTROL) < 0 ? 2 : 0)
                    | (GetKeyState(VK_MENU) < 0 ? 4 : 0) | (wParam == WM_MBUTTONDOWN ? 8 : 0);
            }
        }
        if (clicked && wParam == WM_LBUTTONDOWN && !clicked->is_popup_host && !clicked->fullscreen) {
            HWND page = clicked->browser->GetHost()->GetWindowHandle();
            if (PressHoldsForWindowDrag(page, mouse->pt)) g_pageTopPress = {target, GetAncestor(page, GA_ROOT), mouse->pt};
        }
        // Outside the loop: the app may open or close pages in answer.
        if (clicked) clicked->callbacks.focus_received(clicked->callbacks.context);
    }
    return CallNextHookEx(g_clickHook, code, wParam, lParam);
}

}  // namespace

extern "C" int cra_cef_initialize(const CraCEFSettings *s) {
    if (!s) return 0;
    CreatePumpWindow();
    CefMainArgs main_args(GetModuleHandleW(nullptr));
    CefSettings settings;
    settings.no_sandbox = true;  // The sandbox needs cef_sandbox.lib linked into the exe; later.
    settings.multi_threaded_message_loop = false;
    settings.external_message_pump = true;
    settings.persist_session_cookies = true;
    CefString(&settings.browser_subprocess_path) = Wide(s->helper_path);
    const std::wstring cache_root = CachePath(s->cache_root);
    CefString(&settings.root_cache_path) = cache_root;
    CefString(&settings.cache_path) = cache_root + L"\\Default";
    if (s->log_path) CefString(&settings.log_file) = Wide(s->log_path);
    settings.log_severity = LOGSEVERITY_WARNING;
    if (s->user_agent_product) CefString(&settings.user_agent_product) = Wide(s->user_agent_product);
    if (s->locale && *s->locale) CefString(&settings.locale) = Wide(s->locale);
    settings.background_color = CefColorSetARGB(255, 255, 255, 255);
    CefRefPtr<CraApp> app(new CraApp);
    if (!CefInitialize(main_args, settings, app, nullptr)) {
        g_anotherInstanceNotified = CefGetExitCode() == CEF_RESULT_CODE_NORMAL_EXIT_PROCESS_NOTIFIED;
        return 0;
    }
    ScheduleWork(0);
    if (!g_clickHook) g_clickHook = SetWindowsHookExW(WH_MOUSE, ClickHook, nullptr, GetCurrentThreadId());
    return 1;
}

extern "C" int cra_cef_control_download(uint32_t identifier, CraDownloadControl action) {
    auto it = g_downloadCallbacks.find(identifier);
    if (it == g_downloadCallbacks.end()) return 0;
    switch (action) {
        case CraDownloadControlPause: it->second->Pause(); break;
        case CraDownloadControlResume: it->second->Resume(); break;
        case CraDownloadControlCancel: it->second->Cancel(); break;
    }
    return 1;
}

extern "C" void cra_cef_set_download_locations(const char *lines) {
    std::map<std::string, std::pair<std::wstring, bool>> parsed;
    std::string all = lines ? lines : "";
    size_t start = 0;
    while (start <= all.size()) {
        size_t end = all.find('\n', start);
        if (end == std::string::npos) end = all.size();
        std::string line = all.substr(start, end - start);
        size_t a = line.find('\t'), b = a == std::string::npos ? a : line.find('\t', a + 1);
        if (b != std::string::npos) {
            parsed[line.substr(0, a)] = {Wide(line.substr(a + 1, b - a - 1).c_str()), line.substr(b + 1) == "1"};
        }
        start = end + 1;
    }
    std::lock_guard<std::mutex> lock(g_downloadLocationsLock);
    g_downloadLocations = std::move(parsed);
}

extern "C" void cra_cef_set_page_top_drag(double band, double trailing_inset) {
    g_pageTopDragBand = band > 0 ? band : 0;
    g_pageTopDragTrailingInset = trailing_inset > 0 ? trailing_inset : 0;
    if (g_pageTopDragBand == 0) g_pageTopPress = {};
}

extern "C" int cra_cef_another_instance_was_notified(void) { return g_anotherInstanceNotified ? 1 : 0; }

extern "C" void cra_cef_set_relaunch_handler(void *context, CraRelaunchHandler handler) {
    g_relaunchContext = context;
    g_relaunchHandler = handler;
}

extern "C" void cra_cef_shutdown(void) {
    g_quitting = true;
    if (g_clickHook) {
        UnhookWindowsHookEx(g_clickHook);
        g_clickHook = nullptr;
    }
    std::vector<CraBrowser *> open(g_browsers.begin(), g_browsers.end());
    for (CraBrowser *b : open) cra_browser_close(b);
    if (g_strayClient) g_strayClient->CloseAll();
    // Let Chromium destroy the pages: pump its work and the windows' messages until they are
    // gone, for at most five seconds.
    ULONGLONG deadline = GetTickCount64() + 5000;
    auto strays = [] { return g_strayClient ? g_strayClient->Count() : 0; };
    while ((!g_browsers.empty() || g_liveDevTools > 0 || strays() > 0) && GetTickCount64() < deadline) {
        CefDoMessageLoopWork();
        MSG msg;
        while (PeekMessageW(&msg, nullptr, 0, 0, PM_REMOVE)) {
            TranslateMessage(&msg);
            DispatchMessageW(&msg);
        }
        Sleep(10);
    }
    g_incognitoContext = nullptr;
    g_extensionSettingsObservers.clear();
    g_profileContexts.clear();
    KillPumpTimer();
    if (g_pumpWindow) DestroyWindow(g_pumpWindow);
    g_pumpWindow = nullptr;
    CefShutdown();
}

extern "C" int cra_cef_live_browser_count(void) { return static_cast<int>(g_browsers.size()); }

extern "C" void cra_cef_set_extension_folders(const char *comma_separated) {
    g_extensionFolders = comma_separated ? comma_separated : "";
}

extern "C" void cra_cef_set_content_blocking(int enabled) { cra_blocker::Enabled().store(enabled != 0); }

// Secure DNS lives in Local State, the global preference manager, not in a profile (the Mac's
// #110). Cra keeps no copy, so a choice made in chrome://settings/security shows in Settings too.
namespace {
std::string g_secureDNSReturned;  // backing store for the string the getter returns
}

extern "C" const char *cra_cef_secure_dns_preference(const char *name) {
    if (!g_contextInitialized || g_quitting || !name) return nullptr;
    CefRefPtr<CefPreferenceManager> local = CefPreferenceManager::GetGlobalPreferenceManager();
    CefRefPtr<CefValue> value = local ? local->GetPreference(name) : nullptr;
    if (!value || value->GetType() != VTYPE_STRING) return nullptr;
    g_secureDNSReturned = value->GetString().ToString();
    return g_secureDNSReturned.c_str();
}

extern "C" int cra_cef_secure_dns_is_managed(void) {
    if (!g_contextInitialized || g_quitting) return 0;
    CefRefPtr<CefPreferenceManager> local = CefPreferenceManager::GetGlobalPreferenceManager();
    return local && !(local->CanSetPreference("dns_over_https.mode") && local->CanSetPreference("dns_over_https.templates")) ? 1 : 0;
}

extern "C" int cra_cef_set_secure_dns(const char *mode, const char *templates) {
    if (!g_contextInitialized || g_quitting || !mode || !templates || cra_cef_secure_dns_is_managed()) return 0;
    CefRefPtr<CefPreferenceManager> local = CefPreferenceManager::GetGlobalPreferenceManager();
    if (!local) return 0;
    // Provider first when turning secure on, mode first otherwise, so the network service never
    // sees "secure" without a server in between (as CraCEF.mm).
    std::vector<std::pair<const char *, std::string>> writes = {{"dns_over_https.mode", mode}, {"dns_over_https.templates", templates}};
    if (std::string(mode) == "secure") std::swap(writes[0], writes[1]);
    for (const auto &[name, string] : writes) {
        CefRefPtr<CefValue> value = CefValue::Create();
        value->SetString(string);
        CefString error;
        if (!local->SetPreference(name, value, error)) {
            fprintf(stderr, "CraCEFWin: %s: %s\n", name, error.ToString().c_str());
            return 0;
        }
    }
    return 1;
}

extern "C" void cra_cef_set_https_only(int enabled) {
    if ((enabled != 0) == g_httpsOnly) return;
    g_httpsOnly = enabled != 0;
    // Profiles that load later get it from ApplyProfilePreferences.
    if (!g_contextInitialized || g_quitting) return;
    ApplyHttpsOnly(CefRequestContext::GetGlobalContext());
    for (auto &[path, context] : g_profileContexts) {
        if (g_readyProfiles.count(path)) ApplyHttpsOnly(context);
    }
    if (g_incognitoContext && g_incognitoReady) ApplyHttpsOnly(g_incognitoContext);
}

extern "C" void cra_cef_set_website_appearance(int mode) {
    if (mode < 0 || mode > 2) mode = 0;
    if (mode == g_websiteAppearance) return;
    g_websiteAppearance = mode;
    // Profiles that load later get it from ApplyProfilePreferences.
    if (!g_contextInitialized || g_quitting) return;
    ApplyWebsiteAppearance(CefRequestContext::GetGlobalContext());
    for (auto &[path, context] : g_profileContexts) {
        if (g_readyProfiles.count(path)) ApplyWebsiteAppearance(context);
    }
    if (g_incognitoContext && g_incognitoReady) ApplyWebsiteAppearance(g_incognitoContext);
}

extern "C" void cra_cef_set_force_dark(int enabled) {
    if ((enabled != 0) == g_forceDark) return;
    g_forceDark = enabled != 0;
    // Profiles that load later get it from ApplyProfilePreferences.
    if (!g_contextInitialized || g_quitting) return;
    ApplyForceDark(CefRequestContext::GetGlobalContext());
    for (auto &[path, context] : g_profileContexts) {
        if (g_readyProfiles.count(path)) ApplyForceDark(context);
    }
    if (g_incognitoContext && g_incognitoReady) ApplyForceDark(g_incognitoContext);
}

extern "C" void cra_cef_load_blocked_domains(const char *path) {
    if (!path || !*path) return;
    std::wstring file = Wide(path);
    // ~500 KB of domains: read and parsed off the main thread, then published in one go.
    std::thread([file] {
        std::ifstream in(file, std::ios::binary);
        if (!in) return;
        std::string data((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
        cra_blocker::Publish(cra_blocker::ParseList(data));
    }).detach();
}

extern "C" int cra_cef_blocked_domain_count(void) { return static_cast<int>(cra_blocker::Count()); }

extern "C" void cra_cef_set_blocked_domains(const char *text) {
    // The shared blocker holds the previous snapshot until readers have left it.
    cra_blocker::Publish(cra_blocker::ParseList(text ? std::string_view(text) : std::string_view()));
}

extern "C" void cra_cef_set_paused_hosts(const char *text) {
    cra_blocker::DomainSet paused;
    std::string_view lines(text ? text : "");
    while (!lines.empty()) {
        const auto end = lines.find('\n');
        auto host = cra_blocker::NormalizeHost(lines.substr(0, end));
        if (!host.empty()) paused.insert(std::move(host));
        if (end == std::string_view::npos) break;
        lines.remove_prefix(end + 1);
    }
    cra_blocker::SetPausedHosts(std::move(paused));
}

extern "C" void cra_cef_set_link_menu_background(int background) { g_linkMenuBackground.store(background != 0); }

extern "C" void cra_cef_set_page_start_script(const char *script) {
    std::lock_guard<std::mutex> lock(g_pageStartScriptLock);
    g_pageStartScript = script ? script : "";
}

extern "C" void cra_cef_set_document_start_script(const char *script) {
    std::lock_guard<std::mutex> lock(g_pageStartScriptLock);
    g_documentStartScript = script ? script : "";
}

extern "C" void cra_cef_set_stray_page_handler(void *context, CraStrayPageHandler handler) {
    g_strayPageContext = context;
    g_strayPageHandler = handler;
}

extern "C" void cra_cef_set_extensions_changed_handler(void *context, CraExtensionsChangedHandler handler) {
    g_extensionsChangedContext = context;
    g_extensionsChangedHandler = handler;
}

/// The profile's context for its preferences: only one already loaded, since reading must not start one.
static CefRefPtr<CefRequestContext> LoadedProfile(const char *profile_path) {
    if (!g_contextInitialized || g_quitting) return nullptr;
    std::wstring path = CachePath(profile_path);
    if (path.empty()) return CefRequestContext::GetGlobalContext();
    auto it = g_profileContexts.find(path);
    if (it == g_profileContexts.end() || !g_readyProfiles.count(path)) return nullptr;
    return it->second;
}

extern "C" int cra_cef_set_preference_json(const char *profile_path, const char *name, const char *json) {
    if (!name || !*name || !json) return 0;
    CefRefPtr<CefRequestContext> context = LoadedProfile(profile_path);
    CefRefPtr<CefValue> value = CefParseJSON(CefString(json), JSON_PARSER_RFC);
    if (!context || !value || !context->CanSetPreference(name)) return 0;
    CefString error;
    if (context->SetPreference(name, value, error)) return 1;
    fprintf(stderr, "CraCEFWin: %s: %s\n", name, error.ToString().c_str());
    return 0;
}

extern "C" char *cra_cef_preference_json(const char *profile_path, const char *name) {
    if (!name || !*name) return nullptr;
    CefRefPtr<CefRequestContext> context = LoadedProfile(profile_path);
    CefRefPtr<CefValue> value = context ? context->GetPreference(name) : nullptr;
    if (!value) return nullptr;
    std::string json = CefWriteJSON(value, JSON_WRITER_DEFAULT).ToString();
    char *out = static_cast<char *>(std::malloc(json.size() + 1));
    if (!out) return nullptr;
    std::memcpy(out, json.c_str(), json.size() + 1);
    return out;
}

extern "C" void cra_cef_end_incognito_session(void) {
    g_incognitoContext = nullptr;
    g_incognitoReady = false;
}

extern "C" const char *cra_cef_chromium_version(void) {
    static char version[64];
    snprintf(version, sizeof version, "%d.%d.%d.%d", CHROME_VERSION_MAJOR, CHROME_VERSION_MINOR, CHROME_VERSION_BUILD,
             CHROME_VERSION_PATCH);
    return version;
}

extern "C" const char *cra_cef_version(void) { return CEF_VERSION; }

// MARK: - C surface: browser

extern "C" CraBrowser *cra_browser_create(uintptr_t parent, int x, int y, int width, int height, const char *url,
                                          CraBrowserCallbacks callbacks) {
    return cra_browser_create_in(parent, x, y, width, height, url, 0, nullptr, callbacks);
}

namespace {
CraBrowser *CreateBrowserIn(uintptr_t parent, int x, int y, int width, int height, const char *url, int incognito,
                            const char *profile_path, CraBrowserCallbacks callbacks, bool visible,
                            const char *start_script = nullptr);
}

extern "C" CraBrowser *cra_browser_create_with_start_script(uintptr_t parent, int x, int y, int width, int height,
                                                            const char *url, int incognito, const char *profile_path,
                                                            const char *start_script, CraBrowserCallbacks callbacks) {
    return CreateBrowserIn(parent, x, y, width, height, url, incognito, profile_path, callbacks, true, start_script);
}

extern "C" CraBrowser *cra_browser_create_in(uintptr_t parent, int x, int y, int width, int height, const char *url,
                                             int incognito, const char *profile_path, CraBrowserCallbacks callbacks) {
    return CreateBrowserIn(parent, x, y, width, height, url, incognito, profile_path, callbacks, true);
}

extern "C" CraBrowser *cra_browser_create_hidden_in(uintptr_t parent, int x, int y, int width, int height,
                                                    const char *url, int incognito, const char *profile_path,
                                                    CraBrowserCallbacks callbacks) {
    return CreateBrowserIn(parent, x, y, width, height, url, incognito, profile_path, callbacks, false);
}

namespace {
CraBrowser *CreateBrowserIn(uintptr_t parent, int x, int y, int width, int height, const char *url, int incognito,
                            const char *profile_path, CraBrowserCallbacks callbacks, bool visible,
                            const char *start_script) {
    auto *b = new CraBrowser;
    if (start_script) b->start_script = start_script;
    // Before Create: a window made visible stays so when Chromium's handle isn't there yet for
    // OnAfterCreated's ApplyFrame to hide it (a spare page, PC test 24 Nov 2026).
    b->visible = visible;
    b->incognito = incognito != 0;
    if (!b->incognito) b->profile_path = CachePath(profile_path);
    b->client = new CraClient(b);
    b->callbacks = callbacks;
    b->parent = reinterpret_cast<HWND>(parent);
    b->frame = CefRect(x, y, width, height);
    g_browsers.insert(b);
    if (!url) {
        b->is_popup_host = true;
        return b;
    }
    b->pending_url = url;
    if (g_contextInitialized) {
        b->Create();
    } else {
        g_pendingCreation.push_back(b);
    }
    return b;
}
}  // namespace

extern "C" void cra_browser_set_frame(CraBrowser *b, int x, int y, int width, int height) {
    if (!b) return;
    b->frame = CefRect(x, y, width, height);
    b->ApplyFrame();
}

extern "C" void cra_browser_set_parent(CraBrowser *b, uintptr_t parent) {
    if (!b || !parent) return;
    b->parent = reinterpret_cast<HWND>(parent);
    b->HideCanvas();  // made again in the new one
    if (!b->browser) return b->ApplyFrame();  // Create() uses the new parent
    if (HWND hwnd = b->browser->GetHost()->GetWindowHandle()) SetParent(hwnd, b->parent);
    if (HWND devtools = b->DockedDevToolsWindow()) SetParent(devtools, b->parent);
    if (b->devtools_handle && IsWindow(b->devtools_handle)) SetParent(b->devtools_handle, b->parent);
    b->browser->GetHost()->NotifyMoveOrResizeStarted();
    b->ApplyFrame();
}

extern "C" void cra_browser_set_visible(CraBrowser *b, int visible) {
    if (!b || b->visible == (visible != 0)) return;
    b->visible = visible != 0;
    b->ApplyFrame();
    if (b->browser) b->browser->GetHost()->WasHidden(!b->visible);
}

extern "C" int cra_browser_cover(CraBrowser *b, int fallback) {
    if (!b || !b->browser || !b->visible || b->close_requested) return 0;
    if (b->cover && IsWindow(b->cover)) return 1;
    b->cover = CraPageCoverCreate(b->browser->GetHost()->GetWindowHandle(), fallback);
    return b->cover ? 1 : 0;
}

extern "C" void cra_browser_uncover(CraBrowser *b) {
    if (b) b->Uncover();
}

extern "C" void cra_browser_set_canvas(CraBrowser *b, int rgb) {
    if (!b || b->canvas == rgb) return;
    b->EndCanvas();
    b->canvas = rgb;
    if (rgb < 0) return;
    b->ApplyFrame();
    CefPostTask(TID_UI, new KeepCanvas(b, b->serial, 0));
}

extern "C" void cra_browser_set_focused(CraBrowser *b, int focused) {
    if (!b) return;
    // A new page is made asynchronously; without this, focus stayed on the page shown before.
    b->focus_pending = focused != 0 && !b->browser;
    if (!b->browser) return;
    // CEF's SetFocus doesn't move Win32 focus off XAML's input site, so keys would stay there.
    if (focused) {
        if (HWND hwnd = b->browser->GetHost()->GetWindowHandle()) SetFocus(hwnd);
    }
    b->browser->GetHost()->SetFocus(focused != 0);
}

extern "C" void cra_browser_load_url(CraBrowser *b, const char *url) {
    if (!b || !url) return;
    if (b->browser) {
        b->browser->GetMainFrame()->LoadURL(Wide(url));
    } else {
        b->pending_url = url;
    }
}

extern "C" void cra_browser_go_back(CraBrowser *b) {
    // Not to a spare's blank start (OnlyBlankBehind): the page says it can't go back there.
    if (b && b->browser && !OnlyBlankBehind(b->browser)) b->browser->GoBack();
}
extern "C" void cra_browser_go_forward(CraBrowser *b) {
    if (b && b->browser) b->browser->GoForward();
}
extern "C" void cra_browser_reload(CraBrowser *b) {
    if (b && b->browser) b->browser->Reload();
}
extern "C" void cra_browser_reload_ignoring_cache(CraBrowser *b) {
    if (b && b->browser) b->browser->ReloadIgnoreCache();
}
extern "C" void cra_browser_stop_loading(CraBrowser *b) {
    if (b && b->browser) b->browser->StopLoad();
}
extern "C" void cra_browser_exit_fullscreen(CraBrowser *b) {
    if (b && b->browser) b->browser->GetHost()->ExitFullscreen(true);
}

extern "C" int cra_browser_is_created(CraBrowser *b) { return b && b->browser ? 1 : 0; }
extern "C" int cra_browser_is_loading(CraBrowser *b) { return b && b->loading ? 1 : 0; }
extern "C" int cra_browser_has_committed_load(CraBrowser *b) { return b && b->committed ? 1 : 0; }

extern "C" double cra_browser_last_click(CraBrowser *b, int *keys) {
    if (keys) *keys = b ? b->last_press_keys : 0;
    if (!b || !b->last_press_tick) return -1;
    return (GetTickCount64() - b->last_press_tick) / 1000.0;
}

extern "C" void cra_browser_take_click(CraBrowser *b) {
    if (b) b->last_press_tick = 0;
}
extern "C" int cra_browser_navigation_starts(CraBrowser *b) { return b ? b->navigation_starts : 0; }

extern "C" double cra_browser_navigation_age(CraBrowser *b) {
    if (!b || !b->navigation_tick) return -1;
    return (GetTickCount64() - b->navigation_tick) / 1000.0;
}

extern "C" const char *cra_browser_navigating_url(CraBrowser *b) {
    if (!b) return "";
    b->returned = b->navigating_url;
    return b->returned.c_str();
}
extern "C" int cra_browser_can_go_back(CraBrowser *b) { return b && b->can_go_back ? 1 : 0; }
extern "C" int cra_browser_can_go_forward(CraBrowser *b) { return b && b->can_go_forward ? 1 : 0; }
extern "C" int cra_browser_closed_by_page(CraBrowser *b) { return b && b->closed_by_page ? 1 : 0; }
extern "C" int cra_browser_has_document(CraBrowser *b) { return b && b->browser && b->browser->HasDocument() ? 1 : 0; }

extern "C" const char *cra_browser_current_url(CraBrowser *b) {
    if (!b) return "";
    b->returned = b->current_url;
    return b->returned.c_str();
}

extern "C" const char *cra_browser_current_title(CraBrowser *b) {
    if (!b) return "";
    b->returned = b->current_title;
    return b->returned.c_str();
}

extern "C" double cra_browser_zoom_level(CraBrowser *b) {
    return b && b->browser ? b->browser->GetHost()->GetZoomLevel() : 0;
}
extern "C" void cra_browser_set_zoom_level(CraBrowser *b, double level) {
    if (b && b->browser) b->browser->GetHost()->SetZoomLevel(level);
}

extern "C" void cra_browser_find(CraBrowser *b, const char *text, int forward, int match_case, int find_next) {
    if (b && b->browser && text) b->browser->GetHost()->Find(Wide(text), forward != 0, match_case != 0, find_next != 0);
}
extern "C" void cra_browser_stop_finding(CraBrowser *b, int clear_selection) {
    if (b && b->browser) b->browser->GetHost()->StopFinding(clear_selection != 0);
}
extern "C" void cra_browser_set_audio_muted(CraBrowser *b, int muted) {
    if (!b) return;
    // Kept, so a page muted before Chromium made it starts muted and stays muted on its next page.
    b->audio_muted = muted != 0;
    if (b->browser) b->browser->GetHost()->SetAudioMuted(muted != 0);
}

extern "C" void cra_browser_answer_permission(CraBrowser *b, uint64_t request_id, int allowed) {
    if (!b) return;
    if (auto it = b->prompt_callbacks.find(request_id); it != b->prompt_callbacks.end()) {
        CefRefPtr<CefPermissionPromptCallback> cb = it->second;
        b->prompt_callbacks.erase(it);
        CraClient::answering_prompt_ = true;
        cb->Continue(allowed ? CEF_PERMISSION_RESULT_ACCEPT : CEF_PERMISSION_RESULT_DENY);
        CraClient::answering_prompt_ = false;
    } else if (auto m = b->media_callbacks.find(request_id); m != b->media_callbacks.end()) {
        m->second.first->Continue(allowed ? m->second.second : CEF_MEDIA_PERMISSION_NONE);
        b->media_callbacks.erase(m);
    }
}

extern "C" void cra_browser_execute_javascript_in_dev_tools(CraBrowser *b, const char *script) {
    if (!b || !b->devtools_browser || !script) return;
    CefRefPtr<CefFrame> f = b->devtools_browser->GetMainFrame();
    if (f) f->ExecuteJavaScript(Wide(script), f->GetURL(), 0);
}

extern "C" void cra_browser_set_dev_tools_handle_look(CraBrowser *b, const double *locations, const double *whites, int count,
                                                      double dot_diameter, double dot_white, double dot_alpha) {
    if (!b) return;
    b->handle_stops.clear();
    for (int i = 0; locations && whites && i < count; ++i) b->handle_stops.emplace_back(locations[i], whites[i]);
    b->handle_dot = dot_diameter;
    b->handle_dot_white = dot_white;
    b->handle_dot_alpha = dot_alpha;
    if (b->devtools_handle && IsWindow(b->devtools_handle)) InvalidateRect(b->devtools_handle, nullptr, FALSE);
}

extern "C" void cra_browser_execute_javascript(CraBrowser *b, const char *script) {
    if (b && b->browser && script) {
        CefRefPtr<CefFrame> frame = b->browser->GetMainFrame();
        frame->ExecuteJavaScript(Wide(script), frame->GetURL(), 0);
    }
}

extern "C" int cra_cef_data_folder_lock_state(const char *folder) {
    if (!folder) return 3;
    std::wstring path = Wide(folder);
    if (!path.empty() && path.back() != L'\\' && path.back() != L'/') path += L'\\';
    path += L"lockfile";
    HANDLE file = CreateFileW(path.c_str(), GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE | FILE_SHARE_DELETE, nullptr,
                              OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (file != INVALID_HANDLE_VALUE) {
        CloseHandle(file);
        return 1;
    }
    DWORD error = GetLastError();
    if (error == ERROR_FILE_NOT_FOUND || error == ERROR_PATH_NOT_FOUND) return 0;
    return error == ERROR_SHARING_VIOLATION ? 2 : 3;
}

extern "C" void cra_browser_execute_javascript_in_subframes(CraBrowser *b, const char *script) {
    if (!b || !b->browser || !script) return;
    std::vector<CefString> ids;
    b->browser->GetFrameIdentifiers(ids);
    CefString code = Wide(script);
    for (const CefString &id : ids) {
        CefRefPtr<CefFrame> frame = b->browser->GetFrameByIdentifier(id);
        if (frame && frame->IsValid() && !frame->IsMain()) frame->ExecuteJavaScript(code, frame->GetURL(), 0);
    }
}

extern "C" void cra_browser_show_dev_tools(CraBrowser *b) {
    if (!b || !b->browser || b->close_requested) return;
    bool open = b->devtools_browser != nullptr;
    // Opens them through OnBeforeDevToolsPopup, or brings open ones forward.
    b->browser->GetHost()->ShowDevTools(CefWindowInfo(), nullptr, CefBrowserSettings(), CefPoint());
    // Open DevTools take the action now; new ones once their frontend has loaded (Prepare).
    if (open && b->devtools_browser && !b->devtools_browser->IsLoading()) b->RunDevToolsAction();
}
extern "C" void cra_browser_close_dev_tools(CraBrowser *b) {
    if (!b || !b->browser) return;
    b->devtools_relocating = false;
    b->browser->GetHost()->CloseDevTools();
}
extern "C" int cra_browser_has_dev_tools(CraBrowser *b) { return b && b->devtools_browser ? 1 : 0; }
extern "C" void cra_browser_set_dev_tools_action(CraBrowser *b, const char *action) {
    if (b) b->devtools_action = action ? action : "";
}
extern "C" void cra_browser_apply_dev_tools_action(CraBrowser *b) {
    if (b && b->devtools_browser && !b->devtools_browser->IsLoading()) b->RunDevToolsAction();
}
extern "C" void cra_browser_print(CraBrowser *b) {
    if (b && b->browser) b->browser->GetHost()->Print();
}
extern "C" void cra_browser_view_source(CraBrowser *b) {
    if (!b || !b->browser || b->close_requested || !b->callbacks.view_source_requested) return;
    if (CefRefPtr<CefFrame> frame = b->browser->GetMainFrame())
        b->callbacks.view_source_requested(b->callbacks.context, frame->GetURL().ToString().c_str());
}

extern "C" int cra_browser_run_chrome_command(CraBrowser *b, const char *name) {
    if (!b || !b->browser || b->close_requested || !name) return 0;
    int command = cef_id_for_command_id_name(name);
    if (command <= 0 || !b->browser->GetHost()->CanExecuteChromeCommand(command)) return 0;
    b->browser->GetHost()->ExecuteChromeCommand(command, CEF_WOD_CURRENT_TAB);
    return 1;
}

extern "C" void cra_browser_send_dev_tools_method(CraBrowser *b, const char *method, const char *params, void *context,
                                                  CraDevToolsResult done) {
    auto fail = [&](const char *why) {
        std::string error = std::string("{\"message\":\"") + why + "\"}";
        if (done) done(context, 0, error.c_str(), error.size());
    };
    if (!b || !b->browser || b->close_requested || !method) return fail("no page");
    if (!b->devtools) {
        b->devtools = new DevToolsObserver();
        b->devtools_registration = b->browser->GetHost()->AddDevToolsMessageObserver(b->devtools);
    }
    int id = ++b->next_devtools_id;
    // Method names are plain identifiers ("Domain.method"): nothing to escape.
    std::string message = "{\"id\":" + std::to_string(id) + ",\"method\":\"" + method +
                          "\",\"params\":" + (params && *params ? params : "{}") + "}";
    b->devtools->pending[id] = {context, done};
    if (!b->browser->GetHost()->SendDevToolsMessage(message.data(), message.size())) {
        b->devtools->pending.erase(id);
        fail("SendDevToolsMessage failed");
    }
}

namespace {

/// The page on screen's SSL status, nil before anything has committed.
CefRefPtr<CefSSLStatus> SSLStatus(CraBrowser *b) {
    if (!b || !b->browser) return nullptr;
    CefRefPtr<CefNavigationEntry> entry = b->browser->GetHost()->GetVisibleNavigationEntry();
    return entry ? entry->GetSSLStatus() : nullptr;
}

/// The server's certificate, then its issuers, DER encoded.
std::vector<std::vector<uint8_t>> Certificates(CefRefPtr<CefSSLStatus> ssl) {
    std::vector<std::vector<uint8_t>> out;
    CefRefPtr<CefX509Certificate> cert = ssl ? ssl->GetX509Certificate() : nullptr;
    if (!cert) return out;
    auto add = [&](CefRefPtr<CefBinaryValue> der) {
        if (!der || !der->GetSize()) return;
        std::vector<uint8_t> bytes(der->GetSize());
        der->GetData(bytes.data(), bytes.size(), 0);
        out.push_back(std::move(bytes));
    };
    add(cert->GetDEREncoded());
    CefX509Certificate::IssuerChainBinaryList chain;
    cert->GetDEREncodedIssuerChain(chain);
    for (auto &der : chain) add(der);
    return out;
}

}  // namespace

extern "C" int cra_browser_ssl_status(CraBrowser *b, CraSSLStatus *out) {
    if (!out) return 0;
    *out = CraSSLStatus{};
    CefRefPtr<CefSSLStatus> ssl = SSLStatus(b);
    if (!ssl) return 0;
    out->secure_connection = ssl->IsSecureConnection() ? 1 : 0;
    out->cert_status = static_cast<uint32_t>(ssl->GetCertStatus());
    out->content_status = static_cast<uint32_t>(ssl->GetContentStatus());
    out->has_certificate = ssl->GetX509Certificate() ? 1 : 0;
    return 1;
}

extern "C" int cra_browser_show_certificate(CraBrowser *b, uintptr_t owner) {
    std::vector<std::vector<uint8_t>> ders = Certificates(SSLStatus(b));
    if (ders.empty()) return 0;
    // cryptui.dll's viewer, the one Explorer and Edge show; loaded when first asked for.
    using ViewContext = BOOL(WINAPI *)(DWORD, const void *, HWND, LPCWSTR, DWORD, void *);
    static ViewContext view = [] {
        HMODULE ui = LoadLibraryExW(L"cryptui.dll", nullptr, LOAD_LIBRARY_SEARCH_SYSTEM32);
        return ui ? reinterpret_cast<ViewContext>(GetProcAddress(ui, "CryptUIDlgViewContext")) : nullptr;
    }();
    if (!view) return 0;
    // The issuers in the certificate's own store, so the dialog's Certification Path finds them.
    HCERTSTORE store = CertOpenStore(CERT_STORE_PROV_MEMORY, 0, 0, CERT_STORE_CREATE_NEW_FLAG, nullptr);
    if (!store) return 0;
    for (size_t i = 1; i < ders.size(); i++) {
        CertAddEncodedCertificateToStore(store, X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, ders[i].data(),
                                         static_cast<DWORD>(ders[i].size()), CERT_STORE_ADD_ALWAYS, nullptr);
    }
    PCCERT_CONTEXT leaf = nullptr;
    int shown = 0;
    if (CertAddEncodedCertificateToStore(store, X509_ASN_ENCODING | PKCS_7_ASN_ENCODING, ders[0].data(),
                                         static_cast<DWORD>(ders[0].size()), CERT_STORE_ADD_ALWAYS, &leaf) &&
        leaf) {
        const DWORD kCertificateContext = 1;  // CERT_STORE_CERTIFICATE_CONTEXT
        view(kCertificateContext, leaf, reinterpret_cast<HWND>(owner), nullptr, 0, nullptr);
        CertFreeCertificateContext(leaf);
        shown = 1;
    }
    CertCloseStore(store, 0);
    return shown;
}

extern "C" void cra_browser_close(CraBrowser *b) {
    if (!b || !g_browsers.count(b) || b->close_requested) return;
    b->close_requested = true;
    b->EndCanvas();
    if (b->browser) {
        // DevTools first, as Chrome closes a tab's; they never outlive their page.
        if (b->devtools_browser) b->browser->GetHost()->CloseDevTools();
        b->browser->GetHost()->CloseBrowser(true);  // OnBeforeClose finishes it
    } else if (b->is_popup_host || !g_contextInitialized) {
        b->Finish();  // no page was ever made
    }
    // Otherwise CreateBrowser is in flight: OnAfterCreated closes it.
}

extern "C" void cra_shell_show_in_folder(const char *path) {
    if (!path || !*path) return;
    std::wstring file = Wide(path);
    PIDLIST_ABSOLUTE item = ILCreateFromPathW(file.c_str());
    if (!item) return;
    SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
    ILFree(item);
}

namespace {

/// One cra_fetch_url: the body as it comes, then `done` once with the status (0 when the request
/// failed before an answer).
class CraFetch : public CefURLRequestClient {
public:
    CraFetch(void *context, CraFetchResult done) : context_(context), done_(done) {}
    void OnRequestComplete(CefRefPtr<CefURLRequest> request) override;
    void OnUploadProgress(CefRefPtr<CefURLRequest>, int64_t, int64_t) override {}
    void OnDownloadProgress(CefRefPtr<CefURLRequest>, int64_t, int64_t) override {}
    void OnDownloadData(CefRefPtr<CefURLRequest>, const void *data, size_t length) override {
        body_.append(static_cast<const char *>(data), length);
    }
    bool GetAuthCredentials(bool, const CefString &, int, const CefString &, const CefString &,
                            CefRefPtr<CefAuthCallback>) override { return false; }
private:
    void *context_;
    CraFetchResult done_;
    std::string body_;
    IMPLEMENT_REFCOUNTING(CraFetch);
};

/// Requests in flight, kept until they answer.
std::vector<CefRefPtr<CefURLRequest>> g_fetches;

void CraFetch::OnRequestComplete(CefRefPtr<CefURLRequest> request) {
    CefRefPtr<CefResponse> response = request->GetResponse();
    int status = request->GetRequestStatus() == UR_SUCCESS && response ? response->GetStatus() : 0;
    CraFetchResult done = done_;
    done_ = nullptr;
    if (done) done(context_, status, body_.data(), body_.size());
    std::erase_if(g_fetches, [&](const CefRefPtr<CefURLRequest> &r) { return r.get() == request.get(); });
}

/// One cra_session_fetch: like CraFetch, with the address that answered and a redirect's Location.
class CraSessionFetch : public CefURLRequestClient {
public:
    CraSessionFetch(void *context, CraSessionFetchResult done) : context_(context), done_(done) {}
    void OnRequestComplete(CefRefPtr<CefURLRequest> request) override;
    void OnUploadProgress(CefRefPtr<CefURLRequest>, int64_t, int64_t) override {}
    void OnDownloadProgress(CefRefPtr<CefURLRequest>, int64_t, int64_t) override {}
    void OnDownloadData(CefRefPtr<CefURLRequest>, const void *data, size_t length) override {
        if (body_.size() + length <= 8 * 1024 * 1024) body_.append(static_cast<const char *>(data), length);
    }
    bool GetAuthCredentials(bool, const CefString &, int, const CefString &, const CefString &,
                            CefRefPtr<CefAuthCallback>) override { return false; }
private:
    void *context_;
    CraSessionFetchResult done_;
    std::string body_;
    IMPLEMENT_REFCOUNTING(CraSessionFetch);
};

void CraSessionFetch::OnRequestComplete(CefRefPtr<CefURLRequest> request) {
    CefRefPtr<CefResponse> response = request->GetResponse();
    int status = response ? response->GetStatus() : 0;
    // A redirect stops the request (UR_FLAG_STOP_ON_REDIRECT); anything else must have succeeded.
    bool redirect = status >= 300 && status < 400;
    if (!redirect && request->GetRequestStatus() != UR_SUCCESS) status = 0;
    std::string url = response ? response->GetURL().ToString() : std::string();
    if (url.empty()) url = request->GetRequest()->GetURL().ToString();
    std::string location = redirect && response ? response->GetHeaderByName("Location").ToString() : std::string();
    CraSessionFetchResult done = done_;
    done_ = nullptr;
    if (done) done(context_, status, url.c_str(), redirect ? location.c_str() : nullptr, body_.data(), body_.size());
    std::erase_if(g_fetches, [&](const CefRefPtr<CefURLRequest> &r) { return r.get() == request.get(); });
}

}  // namespace

extern "C" void cra_session_fetch(const char *url, const char *headers, const char *profile_path, void *context,
                                  CraSessionFetchResult done) {
    CefRefPtr<CefRequest> request = CefRequest::Create();
    request->SetURL(url ? url : "");
    request->SetMethod("GET");
    CefRequest::HeaderMap map;
    std::string lines = headers ? headers : "";
    size_t start = 0;
    while (start < lines.size()) {
        size_t end = lines.find('\n', start);
        if (end == std::string::npos) end = lines.size();
        std::string line = lines.substr(start, end - start);
        size_t colon = line.find(':');
        if (colon != std::string::npos && colon > 0) {
            size_t value = line.find_first_not_of(' ', colon + 1);
            map.insert(std::make_pair(line.substr(0, colon), value == std::string::npos ? std::string() : line.substr(value)));
        }
        start = end + 1;
    }
    request->SetHeaderMap(map);
    request->SetFlags(UR_FLAG_ALLOW_STORED_CREDENTIALS | UR_FLAG_SKIP_CACHE | UR_FLAG_STOP_ON_REDIRECT);
    std::wstring path = profile_path && *profile_path ? CachePath(profile_path) : std::wstring();
    CefRefPtr<CraSessionFetch> client = new CraSessionFetch(context, done);
    CefRefPtr<CefURLRequest> started = CefURLRequest::Create(request, client.get(), ProfileContext(path));
    if (!started) {
        if (done) done(context, 0, url ? url : "", nullptr, nullptr, 0);
        return;
    }
    g_fetches.push_back(started);
}

extern "C" void cra_fetch_url(const char *url, const char *profile_path, void *context, CraFetchResult done) {
    CefRefPtr<CefRequest> request = CefRequest::Create();
    request->SetURL(url ? url : "");
    request->SetMethod("GET");
    // The profile's own cookies go with it, as a page's request in that profile would send them.
    request->SetFlags(UR_FLAG_ALLOW_STORED_CREDENTIALS | UR_FLAG_SKIP_CACHE);
    std::wstring path = profile_path && *profile_path ? CachePath(profile_path) : std::wstring();
    CefRefPtr<CraFetch> client = new CraFetch(context, done);
    CefRefPtr<CefURLRequest> started = CefURLRequest::Create(request, client.get(), ProfileContext(path));
    if (!started) {
        if (done) done(context, 0, nullptr, 0);
        return;
    }
    g_fetches.push_back(started);
}
