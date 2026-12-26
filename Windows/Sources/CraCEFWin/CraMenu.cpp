// A native menu at the pointer (CraCEFWin.h, cra_popup_menu). Main thread.
#include "CraCEFWin.h"

#include <windows.h>

#include <memory>
#include <string>
#include <vector>

namespace {

const UINT kOpen = WM_APP + 1;

struct Request {
    HWND owner;
    POINT at;
    std::vector<std::wstring> titles;  // empty for a separator
    std::vector<bool> disabled;
    void *context;
    CraMenuResult done;
};

std::wstring Wide(const char *utf8) {
    if (!utf8 || !*utf8) return std::wstring();
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    std::wstring out(n > 0 ? n - 1 : 0, L'\0');
    if (n > 1) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), n);
    return out;
}

int Track(const Request &request) {
    if (!IsWindow(request.owner)) return 0;
    HMENU menu = CreatePopupMenu();
    if (!menu) return 0;
    for (size_t i = 0; i < request.titles.size(); i++) {
        if (request.titles[i].empty()) {
            AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        } else {
            AppendMenuW(menu, MF_STRING | (request.disabled[i] ? MF_GRAYED : 0u), static_cast<UINT_PTR>(i + 1), request.titles[i].c_str());
        }
    }
    // The menu closes on a click elsewhere only when its owner is in front.
    SetForegroundWindow(request.owner);
    const int chosen = static_cast<int>(
        TrackPopupMenuEx(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON, request.at.x, request.at.y, request.owner, nullptr));
    DestroyMenu(menu);
    return chosen;
}

LRESULT CALLBACK MenuProc(HWND window, UINT message, WPARAM wparam, LPARAM lparam) {
    if (message != kOpen) return DefWindowProcW(window, message, wparam, lparam);
    std::unique_ptr<Request> request(reinterpret_cast<Request *>(lparam));
    const int chosen = Track(*request);
    request->done(request->context, chosen);
    return 0;
}

HWND Poster() {
    static HWND window = nullptr;
    if (window) return window;
    WNDCLASSEXW c{};
    c.cbSize = sizeof(c);
    c.lpfnWndProc = MenuProc;
    c.hInstance = GetModuleHandleW(nullptr);
    c.lpszClassName = L"CraMenu";
    RegisterClassExW(&c);
    window = CreateWindowExW(0, c.lpszClassName, L"", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, c.hInstance, nullptr);
    return window;
}

}  // namespace

extern "C" void cra_popup_menu(uintptr_t owner, const char *const *titles, const uint8_t *disabled, size_t count, void *context,
                               CraMenuResult done) {
    auto request = std::make_unique<Request>();
    request->owner = reinterpret_cast<HWND>(owner);
    GetCursorPos(&request->at);
    for (size_t i = 0; i < count; i++) {
        request->titles.push_back(Wide(titles[i]));
        request->disabled.push_back(disabled && disabled[i]);
    }
    request->context = context;
    request->done = done;
    // Never from here: a menu runs a message loop of its own, and the caller is mostly a XAML event. A program that read
    // the open menu through UI Automation had XAML answer it in the middle of that event, and XAML ended Cra
    // (0xc000027b, PC test, 25 Dec 2026).
    HWND poster = Poster();
    if (poster && PostMessageW(poster, kOpen, 0, reinterpret_cast<LPARAM>(request.get()))) {
        request.release();
    } else {
        done(context, 0);
    }
}
