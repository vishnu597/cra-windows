// A picture of a page laid over its own window (CraCEFWin.h, cra_browser_cover): what was on
// screen stays there while Chromium resizes the page for a capture (CraCore's PageCaptureFreeze)
// or has no frame of the next page yet (PageHandover). A child window beside the page's, just
// above it, that the mouse goes through. Plain Win32; nothing here touches CEF. Main thread.
#include "CraPageCover.h"

#include <cstdint>

#ifndef PW_RENDERFULLCONTENT
#define PW_RENDERFULLCONTENT 0x00000002
#endif

namespace {

const wchar_t *kCoverClass = L"CraPageCover";

struct Picture {
    HDC dc = nullptr;
    HBITMAP bitmap = nullptr;
    HGDIOBJ before = nullptr;
    uint32_t *pixels = nullptr;
    int width = 0, height = 0;

    bool Make(int w, int h) {
        BITMAPINFO info{};
        info.bmiHeader.biSize = sizeof(info.bmiHeader);
        info.bmiHeader.biWidth = w;
        info.bmiHeader.biHeight = -h;  // top down
        info.bmiHeader.biPlanes = 1;
        info.bmiHeader.biBitCount = 32;
        info.bmiHeader.biCompression = BI_RGB;
        void *bits = nullptr;
        dc = CreateCompatibleDC(nullptr);
        bitmap = dc ? CreateDIBSection(dc, &info, DIB_RGB_COLORS, &bits, nullptr, 0) : nullptr;
        if (!bitmap || !bits) return false;
        before = SelectObject(dc, bitmap);
        pixels = static_cast<uint32_t *>(bits);
        width = w;
        height = h;
        return true;
    }

    Picture() = default;
    Picture(const Picture &) = delete;
    Picture &operator=(const Picture &) = delete;
    ~Picture() {
        if (before) SelectObject(dc, before);
        if (bitmap) DeleteObject(bitmap);
        if (dc) DeleteDC(dc);
    }
};

LRESULT CALLBACK CoverProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    auto *picture = reinterpret_cast<Picture *>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    switch (message) {
    case WM_NCHITTEST:
        return HTTRANSPARENT;
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(hwnd, &ps);
        if (picture) BitBlt(dc, 0, 0, picture->width, picture->height, picture->dc, 0, 0, SRCCOPY);
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_NCDESTROY:
        SetWindowLongPtrW(hwnd, GWLP_USERDATA, 0);
        delete picture;
        break;
    }
    return DefWindowProcW(hwnd, message, wParam, lParam);
}

/// The part of `top`'s own picture that `area` (screen pixels) covers. PrintWindow draws the window
/// as the compositor has it, without the windows over it (the loading bar, another app's).
bool Take(HWND top, const RECT &area, Picture &out) {
    RECT frame{};
    if (!GetWindowRect(top, &frame)) return false;
    Picture whole;
    if (!whole.Make(frame.right - frame.left, frame.bottom - frame.top)) return false;
    if (!PrintWindow(top, whole.dc, PW_RENDERFULLCONTENT)) return false;
    if (!BitBlt(out.dc, 0, 0, out.width, out.height, whole.dc, area.left - frame.left, area.top - frame.top, SRCCOPY)) return false;
    GdiFlush();
    // All black: the compositor had nothing to give.
    const size_t count = static_cast<size_t>(out.width) * out.height;
    for (size_t i = 0; i < count; ++i) {
        if (out.pixels[i] & 0x00FFFFFF) return true;
    }
    return false;
}

}  // namespace

HWND CraPageCoverCreate(HWND page, int fallback) {
    HWND parent = page ? GetParent(page) : nullptr;
    HWND top = page ? GetAncestor(page, GA_ROOT) : nullptr;
    if (!parent || !top || !IsWindowVisible(page) || IsIconic(top)) return nullptr;
    RECT area{};
    GetWindowRect(page, &area);
    const int w = area.right - area.left, h = area.bottom - area.top;
    if (w <= 0 || h <= 0) return nullptr;

    auto *picture = new Picture();
    if (!picture->Make(w, h)) {
        delete picture;
        return nullptr;
    }
    if (!Take(top, area, *picture)) {
        if (fallback < 0) {
            delete picture;
            return nullptr;
        }
        const size_t count = static_cast<size_t>(w) * h;
        for (size_t i = 0; i < count; ++i) picture->pixels[i] = static_cast<uint32_t>(fallback);
    }

    static bool registered = false;
    if (!registered) {
        WNDCLASSEXW c{};
        c.cbSize = sizeof(c);
        c.lpfnWndProc = CoverProc;
        c.hInstance = GetModuleHandleW(nullptr);
        c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
        c.lpszClassName = kCoverClass;
        registered = RegisterClassExW(&c) != 0;
    }
    POINT origin{area.left, area.top};
    ScreenToClient(parent, &origin);
    HWND cover = CreateWindowExW(WS_EX_NOPARENTNOTIFY | WS_EX_NOACTIVATE, kCoverClass, L"", WS_CHILD | WS_CLIPSIBLINGS, origin.x, origin.y,
                                 w, h, parent, nullptr, GetModuleHandleW(nullptr), nullptr);
    if (!cover) {
        delete picture;
        return nullptr;
    }
    SetWindowLongPtrW(cover, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(picture));
    // Just above the page: what floats over the page (the hidden sidebar brought out) stays over it.
    HWND above = GetWindow(page, GW_HWNDPREV);
    while (above == cover) above = GetWindow(above, GW_HWNDPREV);
    SetWindowPos(cover, above ? above : HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE | SWP_SHOWWINDOW);
    UpdateWindow(cover);
    return cover;
}

namespace {

const wchar_t *kCanvasClass = L"CraPageCanvas";

LRESULT CALLBACK CanvasProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    switch (message) {
    case WM_NCHITTEST:
        return HTTRANSPARENT;
    case WM_ERASEBKGND: {
        RECT client;
        GetClientRect(hwnd, &client);
        HBRUSH brush = CreateSolidBrush(static_cast<COLORREF>(GetWindowLongPtrW(hwnd, GWLP_USERDATA)));
        FillRect(reinterpret_cast<HDC>(wParam), &client, brush);
        DeleteObject(brush);
        return 1;
    }
    }
    return DefWindowProcW(hwnd, message, wParam, lParam);
}

}  // namespace

HWND CraPageCanvasPlace(HWND canvas, HWND parent, HWND page, int x, int y, int width, int height, COLORREF color) {
    if (!canvas) {
        static bool registered = false;
        if (!registered) {
            WNDCLASSEXW c{};
            c.cbSize = sizeof(c);
            c.lpfnWndProc = CanvasProc;
            c.hInstance = GetModuleHandleW(nullptr);
            c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
            c.lpszClassName = kCanvasClass;
            registered = RegisterClassExW(&c) != 0;
        }
        canvas = CreateWindowExW(WS_EX_NOPARENTNOTIFY | WS_EX_NOACTIVATE, kCanvasClass, L"", WS_CHILD | WS_CLIPSIBLINGS, x, y, width,
                                 height, parent, nullptr, GetModuleHandleW(nullptr), nullptr);
        if (!canvas) return nullptr;
        SetWindowLongPtrW(canvas, GWLP_USERDATA, static_cast<LONG_PTR>(color));
    }
    // Just above the page, as the picture is: what floats over the page stays over it.
    HWND above = page ? GetWindow(page, GW_HWNDPREV) : nullptr;
    while (above && above == canvas) above = GetWindow(above, GW_HWNDPREV);
    SetWindowPos(canvas, above ? above : HWND_TOP, x, y, width, height, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    UpdateWindow(canvas);
    return canvas;
}

bool CraPageCanvasCovers(HWND canvas, HWND page) {
    for (HWND under = GetWindow(canvas, GW_HWNDNEXT); under; under = GetWindow(under, GW_HWNDNEXT)) {
        if (under == page) return true;
    }
    return false;
}

int CraPageAside(int width) { return -(width > 0 ? width : 0) - 1; }
