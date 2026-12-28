// What a window of Cra's shows where its XAML has drawn nothing yet (CraCEFWin.h, cra_window_set_fill). Main thread.
#include "CraCEFWin.h"

#include <windows.h>

#include <unordered_map>

namespace {

struct Fill {
    WNDPROC previous;
    COLORREF color;
};

std::unordered_map<HWND, Fill> &Fills() {
    static std::unordered_map<HWND, Fill> fills;
    return fills;
}

LRESULT CALLBACK FillProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    const auto found = Fills().find(hwnd);
    if (found == Fills().end()) return DefWindowProcW(hwnd, message, wParam, lParam);
    const Fill fill = found->second;
    if (message == WM_ERASEBKGND) {
        RECT client;
        GetClientRect(hwnd, &client);
        HBRUSH brush = CreateSolidBrush(fill.color);
        FillRect(reinterpret_cast<HDC>(wParam), &client, brush);
        DeleteObject(brush);
        return 1;
    }
    if (message == WM_NCDESTROY) Fills().erase(found);
    return CallWindowProcW(fill.previous, hwnd, message, wParam, lParam);
}

void SetFill(HWND hwnd, COLORREF color) {
    // A window of another thread's (XAML's input) can't be hooked from here, and draws nothing.
    if (GetWindowThreadProcessId(hwnd, nullptr) != GetCurrentThreadId()) return;
    const auto found = Fills().find(hwnd);
    if (found != Fills().end()) {
        found->second.color = color;
        return;
    }
    const auto previous = reinterpret_cast<WNDPROC>(GetWindowLongPtrW(hwnd, GWLP_WNDPROC));
    if (!previous) return;
    Fills()[hwnd] = {previous, color};
    SetWindowLongPtrW(hwnd, GWLP_WNDPROC, reinterpret_cast<LONG_PTR>(FillProc));
}

}  // namespace

extern "C" void cra_window_set_fill(uintptr_t window, uint32_t rgb) {
    HWND hwnd = reinterpret_cast<HWND>(window);
    if (!IsWindow(hwnd)) return;
    const COLORREF color = RGB((rgb >> 16) & 0xFF, (rgb >> 8) & 0xFF, rgb & 0xFF);
    SetFill(hwnd, color);
    EnumChildWindows(hwnd, [](HWND child, LPARAM c) -> BOOL {
        SetFill(child, static_cast<COLORREF>(c));
        return TRUE;
    }, static_cast<LPARAM>(color));
    // Now, not when the message loop next gets to it.
    RedrawWindow(hwnd, nullptr, nullptr, RDW_INVALIDATE | RDW_ERASE | RDW_ERASENOW | RDW_ALLCHILDREN);
}

extern "C" void cra_window_drag_from_sidebar(uintptr_t owner) {
    HWND hwnd = reinterpret_cast<HWND>(owner);
    POINT p{};
    if (!IsWindow(hwnd) || GetForegroundWindow() != hwnd || !GetCursorPos(&p)) return;
    if (GetAsyncKeyState(GetSystemMetrics(SM_SWAPBUTTON) ? VK_RBUTTON : VK_LBUTTON) >= 0) return;
    ReleaseCapture();
    PostMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, MAKELPARAM(p.x, p.y));
}
