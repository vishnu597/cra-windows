// Arc's loading bar at the top middle of a browser window (CraCEFWin.h, MARK: Loading bar): a
// borderless layered window owned by the browser window, over its page, that the mouse goes
// through. The shell computes each frame (CraCore's LoadingIndicator.FrameClock) and this draws it
// with per-pixel alpha. Plain Win32; nothing here touches CEF. Main thread.
#include "CraCEFWin.h"

#include <windows.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <memory>

namespace {

const wchar_t *kLoadingBarClass = L"CraLoadingBar";

LRESULT CALLBACK LoadingBarProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    switch (message) {
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    case WM_NCHITTEST:
        return HTTRANSPARENT;
    }
    return DefWindowProcW(hwnd, message, wParam, lParam);
}

void RegisterLoadingBarClass() {
    static bool done = false;
    if (done) return;
    done = true;
    WNDCLASSEXW c{sizeof(c)};
    c.lpfnWndProc = LoadingBarProc;
    c.hInstance = GetModuleHandleW(nullptr);
    c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    c.lpszClassName = kLoadingBarClass;
    RegisterClassExW(&c);
}

/// How much of the pixel at (px, py) (its centre at +0.5) a capsule from `left` to `right`,
/// `top` to `top + height`, covers: a signed distance to its edge, softened over one pixel.
double CapsuleCoverage(double px, double py, double left, double right, double top, double height) {
    double r = height / 2, cy = top + r;
    double x = px + 0.5, y = py + 0.5;
    double cx = std::clamp(x, left + r, std::max(left + r, right - r));
    double d = std::hypot(x - cx, y - cy) - r;
    return std::clamp(0.5 - d, 0.0, 1.0);
}

}  // namespace

extern "C" uintptr_t cra_loading_bar_create(uintptr_t owner) {
    RegisterLoadingBarClass();
    HWND hwnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, kLoadingBarClass, L"",
                                WS_POPUP, 0, 0, 1, 1, reinterpret_cast<HWND>(owner), nullptr, GetModuleHandleW(nullptr), nullptr);
    return reinterpret_cast<uintptr_t>(hwnd);
}

extern "C" void cra_loading_bar_draw(uintptr_t bar, int x, int y, int width, int height, double scale, double track_width,
                                     double bar_height, double opacity, int lit, double segment_start, double segment_end,
                                     uint32_t ink, double bright_alpha, double track_alpha) {
    HWND hwnd = reinterpret_cast<HWND>(bar);
    if (!hwnd || width <= 0 || height <= 0) return;
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(info.bmiHeader);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;  // top-down
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    HDC screen = GetDC(nullptr);
    HDC dc = CreateCompatibleDC(screen);
    void *bits = nullptr;
    HBITMAP bitmap = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!bitmap || !bits) {
        if (bitmap) DeleteObject(bitmap);
        DeleteDC(dc);
        ReleaseDC(nullptr, screen);
        return;
    }
    HGDIOBJ old = SelectObject(dc, bitmap);
    auto *pixels = static_cast<uint32_t *>(bits);
    std::memset(pixels, 0, static_cast<size_t>(width) * height * 4);

    const double w = std::max(0.0, track_width * scale), h = std::max(1.0, bar_height * scale);
    const double left = (width - w) / 2, right = left + w, top = (height - h) / 2;
    const bool segment = !lit && segment_start >= 0 && segment_end > segment_start;
    const double segLeft = left + w * std::clamp(segment_start, 0.0, 1.0), segRight = left + w * std::clamp(segment_end, 0.0, 1.0);
    const double r = ((ink >> 16) & 0xFF), g = ((ink >> 8) & 0xFF), b = (ink & 0xFF);
    opacity = std::clamp(opacity, 0.0, 1.0);
    for (int py = 0; py < height; ++py) {
        for (int px = 0; px < width; ++px) {
            double cover = w > 0 ? CapsuleCoverage(px, py, left, right, top, h) : 0;
            if (cover <= 0) continue;
            double a = lit ? bright_alpha : track_alpha;
            if (segment) {
                // The bright segment inside the track, its ends softened over a pixel.
                double inside = std::clamp(std::min(px + 1 - segLeft, segRight - px), 0.0, 1.0);
                a = track_alpha + (bright_alpha - track_alpha) * inside;
            }
            double alpha = std::clamp(cover * a * opacity, 0.0, 1.0);
            auto A = static_cast<uint32_t>(std::lround(alpha * 255));
            auto R = static_cast<uint32_t>(std::lround(r * alpha)), G = static_cast<uint32_t>(std::lround(g * alpha)),
                 B = static_cast<uint32_t>(std::lround(b * alpha));
            pixels[py * width + px] = (A << 24) | (R << 16) | (G << 8) | B;  // premultiplied BGRA
        }
    }
    POINT origin{x, y}, source{0, 0};
    SIZE size{width, height};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    UpdateLayeredWindow(hwnd, screen, &origin, &size, dc, &source, 0, &blend, ULW_ALPHA);
    SelectObject(dc, old);
    DeleteObject(bitmap);
    DeleteDC(dc);
    ReleaseDC(nullptr, screen);
    if (!IsWindowVisible(hwnd)) ShowWindow(hwnd, SW_SHOWNOACTIVATE);
}

extern "C" void cra_loading_bar_hide(uintptr_t bar) {
    if (HWND hwnd = reinterpret_cast<HWND>(bar)) ShowWindow(hwnd, SW_HIDE);
}

extern "C" void cra_loading_bar_destroy(uintptr_t bar) {
    if (HWND hwnd = reinterpret_cast<HWND>(bar)) DestroyWindow(hwnd);
}

namespace {

/// Hold the bitmap for the 400 ms animation. Pixel rows are written just once.
struct LaunchBand {
    HWND owner = nullptr;
    HWND window = nullptr;
    HDC dc = nullptr;
    HBITMAP bitmap = nullptr;
    HGDIOBJ previous = nullptr;
    int width = 0;
    int height = 0;

    ~LaunchBand() {
        if (window && GetWindow(window, GW_OWNER) == owner) DestroyWindow(window);
        if (previous && previous != HGDI_ERROR) SelectObject(dc, previous);
        if (bitmap) DeleteObject(bitmap);
        if (dc) DeleteDC(dc);
    }
};

}  // namespace

extern "C" uintptr_t cra_shimmer_create(uintptr_t owner, int width, int height, const uint8_t *rows) {
    if (!owner || !rows || width <= 0 || height <= 0 || static_cast<uint64_t>(width) * height > 16 * 1024 * 1024) return 0;
    auto band = std::make_unique<LaunchBand>();
    band->owner = reinterpret_cast<HWND>(owner);
    band->width = width;
    band->height = height;
    band->window = reinterpret_cast<HWND>(cra_loading_bar_create(owner));
    if (!band->window) return 0;
    band->dc = CreateCompatibleDC(nullptr);
    if (!band->dc) return 0;
    BITMAPINFO image{};
    image.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    image.bmiHeader.biWidth = width;
    image.bmiHeader.biHeight = -height;
    image.bmiHeader.biPlanes = 1;
    image.bmiHeader.biBitCount = 32;
    image.bmiHeader.biCompression = BI_RGB;
    void *bits = nullptr;
    band->bitmap = CreateDIBSection(band->dc, &image, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (!band->bitmap || !bits) return 0;
    band->previous = SelectObject(band->dc, band->bitmap);
    if (!band->previous || band->previous == HGDI_ERROR) return 0;
    // Premultiplied white has the same byte in all four channels.
    const size_t stride = static_cast<size_t>(width) * 4;
    for (int y = 0; y < height; ++y) std::memset(static_cast<uint8_t *>(bits) + y * stride, rows[y], stride);
    return reinterpret_cast<uintptr_t>(band.release());
}

extern "C" int cra_shimmer_draw(uintptr_t handle, int source, int top, int count) {
    auto *band = reinterpret_cast<LaunchBand *>(handle);
    if (!band || source < 0 || top < 0 || count <= 0 || count > band->height
        || source > band->height - count || top > band->height - count) return 0;
    RECT rect{};
    POINT dst{0, top}, src{0, source};
    if (GetWindow(band->window, GW_OWNER) != band->owner || !IsWindowVisible(band->owner) || IsIconic(band->owner)
        || !GetClientRect(band->owner, &rect) || rect.right != band->width || rect.bottom != band->height
        || !ClientToScreen(band->owner, &dst)) return 0;
    SIZE size{band->width, count};
    BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
    if (!UpdateLayeredWindow(band->window, nullptr, &dst, &size, band->dc, &src, 0, &blend, ULW_ALPHA)) return 0;
    if (!IsWindowVisible(band->window)) ShowWindow(band->window, SW_SHOWNOACTIVATE);
    return 1;
}

extern "C" void cra_shimmer_destroy(uintptr_t handle) {
    delete reinterpret_cast<LaunchBand *>(handle);
}
