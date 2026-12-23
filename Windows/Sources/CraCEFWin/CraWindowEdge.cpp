// A line round a window that cuts its own shape (CraCEFWin.h, cra_window_set_edge). Main thread.
#include "CraCEFWin.h"

#include <windows.h>

#include <unordered_map>

namespace {

std::unordered_map<HWND, HWND> &Edges() {
    static std::unordered_map<HWND, HWND> edges;
    return edges;
}

HWND MakeEdge(HWND window) {
    static const wchar_t *kClass = L"CraWindowEdge";
    static bool registered = false;
    if (!registered) {
        WNDCLASSEXW c{};
        c.cbSize = sizeof(c);
        c.lpfnWndProc = DefWindowProcW;
        c.hInstance = GetModuleHandleW(nullptr);
        c.hbrBackground = static_cast<HBRUSH>(GetStockObject(BLACK_BRUSH));
        c.lpszClassName = kClass;
        registered = RegisterClassExW(&c) != 0;
    }
    return CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, kClass, L"", WS_POPUP, 0, 0, 1, 1,
                           GetWindow(window, GW_OWNER), nullptr, GetModuleHandleW(nullptr), nullptr);
}

}  // namespace

extern "C" void cra_window_set_edge(uintptr_t handle, int alpha) {
    HWND window = reinterpret_cast<HWND>(handle);
    HRGN shape = CreateRectRgn(0, 0, 0, 0);
    const bool shows = alpha > 0 && IsWindow(window) && IsWindowVisible(window) && GetWindowRgn(window, shape) != ERROR;
    const auto found = Edges().find(window);
    HWND edge = found == Edges().end() ? nullptr : found->second;
    if (edge && !IsWindow(edge)) edge = nullptr;  // it went with its owner
    if (shows && !edge) edge = MakeEdge(window);
    if (!shows || !edge) {
        if (edge) DestroyWindow(edge);
        Edges().erase(window);
        DeleteObject(shape);
        return;
    }
    Edges()[window] = edge;
    // The window's shape, a pixel wider all round. The window itself covers all but that pixel.
    HRGN wide = CreateRectRgn(0, 0, 0, 0);
    for (int i = 0; i < 9; ++i) {
        const int x = i % 3, y = i / 3;
        OffsetRgn(shape, x, y);
        CombineRgn(wide, wide, shape, RGN_OR);
        OffsetRgn(shape, -x, -y);
    }
    DeleteObject(shape);
    SetWindowRgn(edge, wide, TRUE);  // the edge owns it from here
    SetLayeredWindowAttributes(edge, 0, static_cast<BYTE>(alpha > 255 ? 255 : alpha), LWA_ALPHA);
    RECT frame;
    GetWindowRect(window, &frame);
    SetWindowPos(edge, window, frame.left - 1, frame.top - 1, frame.right - frame.left + 2, frame.bottom - frame.top + 2,
                 SWP_NOACTIVATE | SWP_SHOWWINDOW);
}
