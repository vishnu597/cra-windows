// The clipboard, Windows' Share window and the Save dialog, for the site control center and
// the toasts (CraCEFWin.h, MARK: Shell). Plain Win32, COM and WinRT's ABI; nothing here
// touches CEF. Main thread: the Share window and the Save dialog belong to a window of it.
#include "CraCEFWin.h"

#include <windows.h>
#include <commdlg.h>
#include <dwmapi.h>
#include <ole2.h>
#include <shellapi.h>
#include <shlwapi.h>
#include <shlobj.h>
#include <shobjidl.h>
#include <wincodec.h>
#include <roapi.h>
#include <winstring.h>
#include <wrl/client.h>
#include <wrl/event.h>
#include <wrl/wrappers/corewrappers.h>
#include <windows.applicationmodel.datatransfer.h>
#include <windows.foundation.h>

#include <climits>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <set>
#include <string>
#include <vector>

using Microsoft::WRL::Callback;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HStringReference;
namespace DataTransfer = ABI::Windows::ApplicationModel::DataTransfer;
namespace WinFoundation = ABI::Windows::Foundation;

namespace {

// Spelled out rather than linked from uuid.lib, as in CraImages.cpp.
const CLSID kWICImagingFactory = {0xcacaf262, 0x9370, 0x4615, {0xa1, 0x3b, 0x9f, 0x55, 0x39, 0xda, 0x4c, 0x0a}};
const GUID kPixelFormat32bppBGRA = {0x6fddc324, 0x4e03, 0x4bfe, {0xb1, 0x85, 0x3d, 0x77, 0x76, 0x8d, 0xc9, 0x0f}};
const CLSID kFileSaveDialog = {0xc0b4e2f3, 0xba21, 0x4773, {0x8d, 0xba, 0x33, 0x5e, 0xc9, 0x46, 0xeb, 0x8b}};
// BHID_DataObject (shlguid.h), the shell item's IDataObject.
const GUID kBindDataObject = {0xb8c0bd9f, 0xed24, 0x455c, {0x83, 0xe6, 0xd5, 0x39, 0x0c, 0x4f, 0xe8, 0xc4}};
const CLSID kVirtualDesktopManager = {0xaa509086, 0x5ca9, 0x4c25, {0x8f, 0x95, 0x58, 0x9d, 0x3c, 0x07, 0xb4, 0x8a}};
const CLSID kFileOpenDialog = {0xdc1c5a9c, 0xe88a, 0x4dde, {0xa5, 0xa1, 0x60, 0xf8, 0x2a, 0x20, 0xae, 0xf7}};

std::wstring Wide(const char *utf8) {
    if (!utf8 || !*utf8) return std::wstring();
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    std::wstring out(n > 0 ? n - 1 : 0, L'\0');
    if (n > 1) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), n);
    return out;
}

HStringReference Ref(const std::wstring &s) { return HStringReference(s.c_str(), static_cast<unsigned int>(s.size())); }

/// The clipboard, open for this call. Another app can hold it for a moment: a few tries.
struct Clipboard {
    bool open = false;
    Clipboard() {
        for (int i = 0; i < 10 && !(open = OpenClipboard(nullptr) != 0); i++) Sleep(10);
        if (open) EmptyClipboard();
    }
    ~Clipboard() {
        if (open) CloseClipboard();
    }

    /// Hands `bytes` to the clipboard as `format`, which owns them from then on.
    bool Put(UINT format, const void *bytes, size_t length) {
        HGLOBAL memory = GlobalAlloc(GMEM_MOVEABLE, length);
        if (!memory) return false;
        void *p = GlobalLock(memory);
        if (!p) {
            GlobalFree(memory);
            return false;
        }
        memcpy(p, bytes, length);
        GlobalUnlock(memory);
        if (!SetClipboardData(format, memory)) {
            GlobalFree(memory);
            return false;
        }
        return true;
    }
};

/// The PNG as a packed bottom-up 32 bpp DIB (header, then rows), as CF_DIB wants it.
std::vector<uint8_t> DIBFromPNG(const uint8_t *png, size_t length) {
    std::vector<uint8_t> dib;
    ComPtr<IWICImagingFactory> factory;
    if (FAILED(CoCreateInstance(kWICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) return dib;
    ComPtr<IWICStream> stream;
    ComPtr<IWICBitmapDecoder> decoder;
    ComPtr<IWICBitmapFrameDecode> frame;
    ComPtr<IWICFormatConverter> converter;
    UINT w = 0, h = 0;
    if (FAILED(factory->CreateStream(&stream)) ||
        FAILED(stream->InitializeFromMemory(const_cast<BYTE *>(png), static_cast<DWORD>(length))) ||
        FAILED(factory->CreateDecoderFromStream(stream.Get(), nullptr, WICDecodeMetadataCacheOnDemand, &decoder)) ||
        FAILED(decoder->GetFrame(0, &frame)) || FAILED(frame->GetSize(&w, &h)) || w == 0 || h == 0 ||
        FAILED(factory->CreateFormatConverter(&converter)) ||
        FAILED(converter->Initialize(frame.Get(), kPixelFormat32bppBGRA, WICBitmapDitherTypeNone, nullptr, 0,
                                     WICBitmapPaletteTypeCustom)))
        return dib;
    const size_t stride = size_t(w) * 4, bytes = stride * h;
    std::vector<uint8_t> pixels(bytes);
    if (FAILED(converter->CopyPixels(nullptr, static_cast<UINT>(stride), static_cast<UINT>(bytes), pixels.data())))
        return dib;
    BITMAPINFOHEADER header = {};
    header.biSize = sizeof header;
    header.biWidth = static_cast<LONG>(w);
    header.biHeight = static_cast<LONG>(h);  // bottom-up, the way most apps read a CF_DIB
    header.biPlanes = 1;
    header.biBitCount = 32;
    header.biCompression = BI_RGB;
    header.biSizeImage = static_cast<DWORD>(bytes);
    dib.resize(sizeof header + bytes);
    memcpy(dib.data(), &header, sizeof header);
    for (UINT row = 0; row < h; row++)
        memcpy(dib.data() + sizeof header + size_t(h - 1 - row) * stride, pixels.data() + size_t(row) * stride, stride);
    return dib;
}

// MARK: Share

/// What the next DataRequested hands over (the window asks for it once it opens).
std::wstring g_shareURL, g_shareTitle;
/// Windows whose DataTransferManager already has our handler.
std::set<HWND> g_shareWindows;

int ShareFailed(const char *stage, HRESULT result, bool may_retry = false) {
    fprintf(stderr, "CraCEFWin: Share %s failed (HRESULT 0x%08lX)\n", stage, static_cast<unsigned long>(result));
    return may_retry && result == RPC_E_SERVERCALL_RETRYLATER ? 2 : 0;
}

HRESULT FillShare(DataTransfer::IDataRequestedEventArgs *args) {
    ComPtr<DataTransfer::IDataRequest> request;
    ComPtr<DataTransfer::IDataPackage> package;
    ComPtr<DataTransfer::IDataPackagePropertySet> properties;
    if (!args || FAILED(args->get_Request(&request)) || FAILED(request->get_Data(&package)) ||
        FAILED(package->get_Properties(&properties)))
        return E_FAIL;
    // The Share window shows the title, and needs one.
    std::wstring title = g_shareTitle.empty() ? g_shareURL : g_shareTitle;
    properties->put_Title(Ref(title).Get());
    package->SetText(Ref(g_shareURL).Get());
    ComPtr<WinFoundation::IUriRuntimeClassFactory> uris;
    ComPtr<WinFoundation::IUriRuntimeClass> uri;
    ComPtr<DataTransfer::IDataPackage2> links;
    if (SUCCEEDED(RoGetActivationFactory(HStringReference(RuntimeClass_Windows_Foundation_Uri).Get(), IID_PPV_ARGS(&uris))) &&
        SUCCEEDED(uris->CreateUri(Ref(g_shareURL).Get(), &uri)) && SUCCEEDED(package.As(&links)))
        links->SetWebLink(uri.Get());
    return S_OK;
}

std::wstring DownloadsFolder() {
    PWSTR path = nullptr;
    std::wstring out;
    if (SUCCEEDED(SHGetKnownFolderPath(FOLDERID_Downloads, 0, nullptr, &path)) && path) out = path;
    if (path) CoTaskMemFree(path);
    return out;
}

}  // namespace

extern "C" int cra_clipboard_set_text(const char *text) {
    if (!text) return 0;
    std::wstring wide = Wide(text);
    Clipboard clipboard;
    return clipboard.open && clipboard.Put(CF_UNICODETEXT, wide.c_str(), (wide.size() + 1) * sizeof(wchar_t)) ? 1 : 0;
}

extern "C" char *cra_clipboard_text(void) {
    // Not Clipboard, which empties the clipboard to write it.
    bool open = false;
    for (int i = 0; i < 10 && !(open = OpenClipboard(nullptr) != 0); i++) Sleep(10);
    if (!open) return nullptr;
    char *out = nullptr;
    if (HANDLE data = GetClipboardData(CF_UNICODETEXT)) {
        if (auto *text = static_cast<const wchar_t *>(GlobalLock(data))) {
            int n = WideCharToMultiByte(CP_UTF8, 0, text, -1, nullptr, 0, nullptr, nullptr);
            if (n > 0 && (out = static_cast<char *>(std::malloc(n))) != nullptr &&
                WideCharToMultiByte(CP_UTF8, 0, text, -1, out, n, nullptr, nullptr) != n) {
                std::free(out);
                out = nullptr;
            }
            GlobalUnlock(data);
        }
    }
    CloseClipboard();
    return out;
}

extern "C" int cra_clipboard_set_file(const char *path) {
    if (!path || !*path) return 0;
    std::wstring wide = Wide(path);
    // DROPFILES, then the path and the list's closing empty string.
    std::vector<uint8_t> drop(sizeof(DROPFILES) + (wide.size() + 2) * sizeof(wchar_t), 0);
    auto *files = reinterpret_cast<DROPFILES *>(drop.data());
    files->pFiles = sizeof(DROPFILES);
    files->fWide = TRUE;
    memcpy(drop.data() + sizeof(DROPFILES), wide.c_str(), wide.size() * sizeof(wchar_t));
    Clipboard clipboard;
    return clipboard.open && clipboard.Put(CF_HDROP, drop.data(), drop.size()) ? 1 : 0;
}

extern "C" int cra_shell_recycle(const char *path) {
    if (!path || !*path) return 0;
    // SHFileOperation's list ends in two NULs.
    std::wstring from = Wide(path);
    from.push_back(L'\0');
    SHFILEOPSTRUCTW op{};
    op.wFunc = FO_DELETE;
    op.pFrom = from.c_str();
    op.fFlags = FOF_ALLOWUNDO | FOF_NOCONFIRMATION | FOF_NOERRORUI | FOF_SILENT;
    return SHFileOperationW(&op) == 0 && !op.fAnyOperationsAborted ? 1 : 0;
}

extern "C" int cra_clipboard_set_png(const uint8_t *png, size_t length) {
    if (!png || length == 0 || length > UINT_MAX) return 0;
    std::vector<uint8_t> dib = DIBFromPNG(png, length);
    Clipboard clipboard;
    if (!clipboard.open) return 0;
    static const UINT pngFormat = RegisterClipboardFormatW(L"PNG");
    bool ok = pngFormat && clipboard.Put(pngFormat, png, length);
    if (!dib.empty()) ok = clipboard.Put(CF_DIB, dib.data(), dib.size()) || ok;
    return ok ? 1 : 0;
}

extern "C" int cra_clipboard_set_file_and_png(const char *path, const uint8_t *png, size_t png_length) {
    if (!path || !*path) return 0;
    std::wstring wide = Wide(path);
    // CF_HDROP: a DROPFILES header, then the paths as wide strings, the list ended by an empty one.
    std::vector<uint8_t> drop(sizeof(DROPFILES) + (wide.size() + 2) * sizeof(wchar_t), 0);
    auto *header = reinterpret_cast<DROPFILES *>(drop.data());
    header->pFiles = sizeof(DROPFILES);
    header->fWide = TRUE;
    memcpy(drop.data() + sizeof(DROPFILES), wide.c_str(), wide.size() * sizeof(wchar_t));
    std::vector<uint8_t> dib = png && png_length > 0 && png_length <= UINT_MAX ? DIBFromPNG(png, png_length) : std::vector<uint8_t>();
    Clipboard clipboard;
    if (!clipboard.open) return 0;
    bool ok = clipboard.Put(CF_HDROP, drop.data(), drop.size());
    if (png && png_length > 0) {
        static const UINT pngFormat = RegisterClipboardFormatW(L"PNG");
        if (pngFormat) ok = clipboard.Put(pngFormat, png, png_length) || ok;
        if (!dib.empty()) ok = clipboard.Put(CF_DIB, dib.data(), dib.size()) || ok;
    }
    return ok ? 1 : 0;
}

extern "C" int cra_share_link(uintptr_t owner, const char *url, const char *title) {
    return cra_share_link_attempt(owner, url, title) == 1 ? 1 : 0;
}

extern "C" int cra_share_link_attempt(uintptr_t owner, const char *url, const char *title) {
    HWND window = reinterpret_cast<HWND>(owner);
    if (!window || !url || !*url) return ShareFailed("arguments", E_INVALIDARG);
    ComPtr<IDataTransferManagerInterop> interop;
    ComPtr<DataTransfer::IDataTransferManager> manager;
    HRESULT result = RoGetActivationFactory(HStringReference(RuntimeClass_Windows_ApplicationModel_DataTransfer_DataTransferManager).Get(),
                                           IID_PPV_ARGS(&interop));
    if (FAILED(result)) return ShareFailed("activation", result);
    result = interop->GetForWindow(window, IID_PPV_ARGS(&manager));
    if (FAILED(result)) return ShareFailed("GetForWindow", result);
    g_shareURL = Wide(url);
    g_shareTitle = Wide(title);
    if (!g_shareWindows.count(window)) {
        using Handler = WinFoundation::ITypedEventHandler<DataTransfer::DataTransferManager *, DataTransfer::DataRequestedEventArgs *>;
        auto handler = Callback<Handler>([](DataTransfer::IDataTransferManager *, DataTransfer::IDataRequestedEventArgs *args) {
            return FillShare(args);
        });
        EventRegistrationToken token;
        if (!handler) return ShareFailed("handler allocation", E_OUTOFMEMORY);
        result = manager->add_DataRequested(handler.Get(), &token);
        if (FAILED(result)) return ShareFailed("DataRequested registration", result);
        g_shareWindows.insert(window);
    }
    // The sheet opens only over the window in front; a toast's click may have just handed the
    // front elsewhere.
    HWND root = GetAncestor(window, GA_ROOT);
    if (root && GetForegroundWindow() != root) SetForegroundWindow(root);
    result = interop->ShowShareUIForWindow(window);
    return FAILED(result) ? ShareFailed("ShowShareUIForWindow", result, true) : 1;
}

extern "C" int cra_foreground_draws_nothing(void) {
    HWND front = GetForegroundWindow();
    DWORD cloaked = 0;
    return front && SUCCEEDED(DwmGetWindowAttribute(front, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked ? 1 : 0;
}

extern "C" int cra_popup_menu(uintptr_t owner, const char *const *titles, const uint8_t *disabled, size_t count) {
    HWND window = reinterpret_cast<HWND>(owner);
    HMENU menu = CreatePopupMenu();
    if (!menu || !titles) return 0;
    for (size_t i = 0; i < count; i++) {
        if (!titles[i] || !*titles[i]) {
            AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        } else {
            AppendMenuW(menu, MF_STRING | (disabled && disabled[i] ? MF_GRAYED : 0u), static_cast<UINT_PTR>(i + 1), Wide(titles[i]).c_str());
        }
    }
    POINT p = {};
    GetCursorPos(&p);
    // The menu closes on a click elsewhere only when its owner is in front.
    SetForegroundWindow(window);
    int chosen = static_cast<int>(TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, p.x, p.y, window, nullptr));
    DestroyMenu(menu);
    return chosen;
}

extern "C" void cra_window_set_square(uintptr_t window) {
    HWND hwnd = reinterpret_cast<HWND>(window);
    // DWMWA_WINDOW_CORNER_PREFERENCE = DWMWCP_DONOTROUND, DWMWA_BORDER_COLOR = DWMWA_COLOR_NONE: by
    // number, for an SDK without Windows 11's names.
    const DWORD square = 1, none = 0xFFFFFFFE;
    DwmSetWindowAttribute(hwnd, 33, &square, sizeof(square));
    DwmSetWindowAttribute(hwnd, 34, &none, sizeof(none));
}

extern "C" int cra_window_paint_dark_frame(uintptr_t window, uint32_t ground, uint32_t rim) {
    HWND hwnd = reinterpret_cast<HWND>(window);
    const auto color = [](uint32_t c) -> COLORREF { return RGB((c >> 16) & 0xFF, (c >> 8) & 0xFF, c & 0xFF); };
    // DWMWA_USE_IMMERSIVE_DARK_MODE, DWMWA_CAPTION_COLOR (the frame's) and DWMWA_BORDER_COLOR, by number as above.
    const BOOL dark = TRUE;
    const COLORREF fill = color(ground), line = color(rim);
    DwmSetWindowAttribute(hwnd, 20, &dark, sizeof(dark));
    DwmSetWindowAttribute(hwnd, 35, &fill, sizeof(fill));
    return SUCCEEDED(DwmSetWindowAttribute(hwnd, 34, &line, sizeof(line))) ? 1 : 0;
}

namespace {

// The windows of cra_window_never_activate, all on the main thread.
std::set<HWND> gInactive;

LRESULT CALLBACK KeepInactive(int code, WPARAM wparam, LPARAM lparam) {
    if (code == HCBT_ACTIVATE || code == HCBT_SETFOCUS) {
        // The window about to get it; a child of XAML's (its input site) counts as the one it is in.
        HWND window = reinterpret_cast<HWND>(wparam);
        if (window && gInactive.count(GetAncestor(window, GA_ROOT))) return 1;
    } else if (code == HCBT_DESTROYWND) {
        gInactive.erase(reinterpret_cast<HWND>(wparam));
    }
    return CallNextHookEx(nullptr, code, wparam, lparam);
}

}  // namespace

extern "C" void cra_window_never_activate(uintptr_t window) {
    HWND hwnd = reinterpret_cast<HWND>(window);
    if (!hwnd) return;
    // A click asks this first (WM_MOUSEACTIVATE), so it goes through as a click and nothing else.
    SetWindowLongPtrW(hwnd, GWL_EXSTYLE, GetWindowLongPtrW(hwnd, GWL_EXSTYLE) | WS_EX_NOACTIVATE);
    gInactive.insert(hwnd);
    static HHOOK hook = SetWindowsHookExW(WH_CBT, KeepInactive, nullptr, GetCurrentThreadId());
    (void)hook;
}

extern "C" void cra_window_set_cloaked(uintptr_t window, int cloaked) {
    const BOOL on = cloaked ? TRUE : FALSE;
    if (!on) DwmFlush();  // the frame just handed over is composed first
    DwmSetWindowAttribute(reinterpret_cast<HWND>(window), DWMWA_CLOAK, &on, sizeof(on));
}

extern "C" int cra_downloads_folder(char *out, size_t capacity) {
    if (!out || capacity == 0) return 0;
    out[0] = '\0';
    std::wstring path = DownloadsFolder();
    if (path.empty()) return 0;
    int n = WideCharToMultiByte(CP_UTF8, 0, path.c_str(), -1, out, static_cast<int>(capacity), nullptr, nullptr);
    return n > 0 ? 1 : 0;
}

extern "C" int cra_app_version(char *out, size_t capacity) {
    if (!out || capacity == 0) return 0;
    out[0] = '\0';
    // Cra.exe's own VERSIONINFO (Resources/Cra.rc): its VS_FIXEDFILEINFO, found by its signature,
    // so no version.lib is needed.
    HRSRC info = FindResourceW(nullptr, MAKEINTRESOURCEW(1), MAKEINTRESOURCEW(16));  // RT_VERSION
    if (!info) return 0;
    HGLOBAL loaded = LoadResource(nullptr, info);
    const auto *bytes = loaded ? static_cast<const unsigned char *>(LockResource(loaded)) : nullptr;
    DWORD size = SizeofResource(nullptr, info);
    if (!bytes || size < 52) return 0;
    for (DWORD i = 0; i + 52 <= size; i += 4) {
        DWORD signature = 0;
        std::memcpy(&signature, bytes + i, 4);
        if (signature != 0xFEEF04BD) continue;
        DWORD ms = 0, ls = 0;  // dwProductVersionMS, dwProductVersionLS
        std::memcpy(&ms, bytes + i + 16, 4);
        std::memcpy(&ls, bytes + i + 20, 4);
        int n = std::snprintf(out, capacity, "%u.%u.%u", static_cast<unsigned>(HIWORD(ms)), static_cast<unsigned>(LOWORD(ms)),
                              static_cast<unsigned>(HIWORD(ls)));
        return n > 0 && static_cast<size_t>(n) < capacity ? 1 : 0;
    }
    return 0;
}

extern "C" int cra_pick_folder_dialog(uintptr_t owner, const char *title, char *out, size_t capacity) {
    if (!out || capacity == 0) return 0;
    out[0] = '\0';
    ComPtr<IFileOpenDialog> dialog;
    if (FAILED(CoCreateInstance(kFileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) return 0;
    FILEOPENDIALOGOPTIONS options = 0;
    dialog->GetOptions(&options);
    dialog->SetOptions(options | FOS_PICKFOLDERS | FOS_FORCEFILESYSTEM | FOS_PATHMUSTEXIST);
    if (title) dialog->SetTitle(Wide(title).c_str());
    ComPtr<IShellItem> result;
    PWSTR path = nullptr;
    if (FAILED(dialog->Show(reinterpret_cast<HWND>(owner))) || FAILED(dialog->GetResult(&result)) ||
        FAILED(result->GetDisplayName(SIGDN_FILESYSPATH, &path)) || !path)
        return 0;
    int n = WideCharToMultiByte(CP_UTF8, 0, path, -1, out, static_cast<int>(capacity), nullptr, nullptr);
    CoTaskMemFree(path);
    return n > 0 ? 1 : 0;
}

extern "C" int cra_pick_file_dialog_filtered(uintptr_t owner, const char *title, const char *filter_name, const char *extensions, char *out, size_t capacity) {
    if (!out || capacity == 0) return 0;
    out[0] = '\0';
    ComPtr<IFileOpenDialog> dialog;
    if (FAILED(CoCreateInstance(kFileOpenDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) return 0;
    FILEOPENDIALOGOPTIONS options = 0;
    dialog->GetOptions(&options);
    dialog->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_FILEMUSTEXIST);
    if (title) dialog->SetTitle(Wide(title).c_str());
    std::wstring name = Wide(filter_name ? filter_name : "Files");
    std::wstring pattern = Wide(extensions ? extensions : "*.*");
    COMDLG_FILTERSPEC filter = {name.c_str(), pattern.c_str()};
    if (extensions) dialog->SetFileTypes(1, &filter);
    ComPtr<IShellItem> result;
    PWSTR path = nullptr;
    if (FAILED(dialog->Show(reinterpret_cast<HWND>(owner))) || FAILED(dialog->GetResult(&result)) ||
        FAILED(result->GetDisplayName(SIGDN_FILESYSPATH, &path)) || !path)
        return 0;
    int n = WideCharToMultiByte(CP_UTF8, 0, path, -1, out, static_cast<int>(capacity), nullptr, nullptr);
    CoTaskMemFree(path);
    return n > 0 ? 1 : 0;
}

extern "C" int cra_pick_file_dialog(uintptr_t owner, const char *title, char *out, size_t capacity) {
    return cra_pick_file_dialog_filtered(owner, title, nullptr, nullptr, out, capacity);
}

extern "C" int cra_choose_color(uintptr_t owner, int initial, uint32_t *out) {
    if (!out) return 0;
    // The dialog's 16 custom colours stay for the rest of the run, as Windows' own apps keep them.
    static COLORREF custom[16] = {};
    CHOOSECOLORW choose = {};
    choose.lStructSize = sizeof(choose);
    choose.hwndOwner = reinterpret_cast<HWND>(owner);
    choose.lpCustColors = custom;
    choose.Flags = CC_FULLOPEN | CC_ANYCOLOR;
    if (initial >= 0) {
        const uint32_t rgb = uint32_t(initial);
        choose.rgbResult = RGB((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
        choose.Flags |= CC_RGBINIT;
    }
    if (!ChooseColorW(&choose)) return 0;
    *out = (uint32_t(GetRValue(choose.rgbResult)) << 16) | (uint32_t(GetGValue(choose.rgbResult)) << 8) |
           uint32_t(GetBValue(choose.rgbResult));
    return 1;
}

extern "C" int cra_save_png_dialog(uintptr_t owner, const char *title, const char *file_name, char *out, size_t capacity) {
    return cra_save_file_dialog(owner, title, file_name, "PNG image", "png", out, capacity);
}

extern "C" int cra_save_file_dialog(uintptr_t owner, const char *title, const char *file_name, const char *type_name,
                                    const char *extension, char *out, size_t capacity) {
    return cra_save_file_dialog_types(owner, title, file_name, &type_name, &extension, 1, out, capacity, nullptr);
}

extern "C" int cra_save_file_dialog_types(uintptr_t owner, const char *title, const char *file_name,
                                          const char *const *type_names, const char *const *extensions, size_t count,
                                          char *out, size_t capacity, int *chosen_type) {
    if (!out || capacity == 0 || !type_names || !extensions || count == 0) return 0;
    out[0] = '\0';
    if (chosen_type) *chosen_type = 0;
    for (size_t i = 0; i < count; ++i)
        if (!type_names[i] || !extensions[i]) return 0;
    ComPtr<IFileSaveDialog> dialog;
    if (FAILED(CoCreateInstance(kFileSaveDialog, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&dialog)))) return 0;
    if (title) dialog->SetTitle(Wide(title).c_str());
    if (file_name) dialog->SetFileName(Wide(file_name).c_str());
    std::vector<std::wstring> names, patterns;
    for (size_t i = 0; i < count; ++i) {
        names.push_back(Wide(type_names[i]));
        patterns.push_back(L"*." + Wide(extensions[i]));
    }
    std::vector<COMDLG_FILTERSPEC> types;
    for (size_t i = 0; i < count; ++i) types.push_back({names[i].c_str(), patterns[i].c_str()});
    dialog->SetFileTypes(static_cast<UINT>(count), types.data());
    dialog->SetFileTypeIndex(1);
    // The selected type's extension goes on a name typed without one.
    dialog->SetDefaultExtension(Wide(extensions[0]).c_str());
    std::wstring downloads = DownloadsFolder();
    ComPtr<IShellItem> folder;
    if (!downloads.empty() && SUCCEEDED(SHCreateItemFromParsingName(downloads.c_str(), nullptr, IID_PPV_ARGS(&folder))))
        dialog->SetFolder(folder.Get());
    ComPtr<IShellItem> result;
    PWSTR path = nullptr;
    if (FAILED(dialog->Show(reinterpret_cast<HWND>(owner))) || FAILED(dialog->GetResult(&result)) ||
        FAILED(result->GetDisplayName(SIGDN_FILESYSPATH, &path)) || !path)
        return 0;
    UINT index = 1;
    if (chosen_type && SUCCEEDED(dialog->GetFileTypeIndex(&index)) && index >= 1 && index <= count)
        *chosen_type = static_cast<int>(index - 1);
    int n = WideCharToMultiByte(CP_UTF8, 0, path, -1, out, static_cast<int>(capacity), nullptr, nullptr);
    CoTaskMemFree(path);
    return n > 0 ? 1 : 0;
}

extern "C" int cra_shell_default_app_name(const char *path, char *out, size_t capacity) {
    if (!path || !*path || !out || capacity == 0 || capacity > INT_MAX) return 0;
    out[0] = 0;
    // By the file's extension, as Explorer's Open does.
    std::wstring wide = Wide(path);
    std::wstring extension = PathFindExtensionW(wide.c_str());
    if (extension.empty()) return 0;
    wchar_t name[256] = {};
    DWORD length = ARRAYSIZE(name);
    if (FAILED(AssocQueryStringW(ASSOCF_INIT_IGNOREUNKNOWN | ASSOCF_NOTRUNCATE, ASSOCSTR_FRIENDLYAPPNAME, extension.c_str(),
                                 nullptr, name, &length)) || !name[0]) {
        return 0;
    }
    int n = WideCharToMultiByte(CP_UTF8, 0, name, -1, out, static_cast<int>(capacity), nullptr, nullptr);
    if (n <= 0) {
        out[0] = 0;
        return 0;
    }
    return 1;
}

extern "C" int cra_drag_file_out(const char *path) {
    if (!path || !*path) return -1;
    std::wstring wide = Wide(path);
    if (GetFileAttributesW(wide.c_str()) == INVALID_FILE_ATTRIBUTES) return -1;
    // Drag and drop needs OLE on this thread (COM alone isn't enough); balanced below.
    HRESULT ole = OleInitialize(nullptr);
    int result = -1;
    {
        ComPtr<IShellItem> item;
        ComPtr<IDataObject> data;
        if (SUCCEEDED(SHCreateItemFromParsingName(wide.c_str(), nullptr, IID_PPV_ARGS(&item))) &&
            SUCCEEDED(item->BindToHandler(nullptr, kBindDataObject, IID_PPV_ARGS(&data)))) {
            DWORD effect = DROPEFFECT_NONE;
            // No drop source of our own: the shell's follows the mouse, Esc and the drag image.
            HRESULT hr = SHDoDragDrop(nullptr, data.Get(), nullptr, DROPEFFECT_COPY | DROPEFFECT_LINK, &effect);
            result = hr == DRAGDROP_S_DROP ? 1 : (SUCCEEDED(hr) ? 0 : -1);
        }
    }
    if (SUCCEEDED(ole)) OleUninitialize();
    return result;
}

// The shell's own answer (Task View's desktops), on every version Cra runs on.
extern "C" int cra_window_on_current_desktop(uintptr_t hwnd) {
    ComPtr<IVirtualDesktopManager> manager;
    if (FAILED(CoCreateInstance(kVirtualDesktopManager, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&manager)))) return -1;
    BOOL current = FALSE;
    if (FAILED(manager->IsWindowOnCurrentVirtualDesktop(reinterpret_cast<HWND>(hwnd), &current))) return -1;
    return current ? 1 : 0;
}
