// Arc's link preview at a page's bottom left (CraCEFWin.h, MARK: Link preview): a layered window
// owned by the browser window, never focused, that the mouse goes through, so the page keeps the
// hover that shows it. A capsule in the space's dark shade with a white rim at 20 %, the address in
// dim 12 DIP semibold text and, while a key is held, what a click does with the address bright
// (CraCore's LinkPreview decides the words and the fill). Plain Win32 and GDI+. Main thread.
#include "CraCEFWin.h"

#include <windows.h>
#include <objidl.h>

#include <algorithm>
// GDI+'s headers use min and max, which NOMINMAX takes away.
namespace Gdiplus {
using std::max;
using std::min;
}  // namespace Gdiplus
#include <gdiplus.h>

#include <cmath>
#include <string>

namespace {

const wchar_t *kLinkPreviewClass = L"CraLinkPreview";
const wchar_t *kFamily = L"Segoe UI Semibold";
// The Mac's StatusBubbleView: 24 tall, 10 in from each end, dim text at 175/255, the address white.
const double kHeight = 24, kPadding = 10, kFontSize = 12;

std::wstring Wide(const char *utf8) {
    if (!utf8 || !*utf8) return std::wstring();
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    std::wstring out(n > 0 ? n - 1 : 0, L'\0');
    if (n > 1) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), n);
    return out;
}

void StartGdiplus() {
    static ULONG_PTR token = 0;
    if (!token) {
        Gdiplus::GdiplusStartupInput input;
        Gdiplus::GdiplusStartup(&token, &input, nullptr);
    }
}

LRESULT CALLBACK LinkPreviewProc(HWND hwnd, UINT message, WPARAM wParam, LPARAM lParam) {
    switch (message) {
    case WM_MOUSEACTIVATE:
        return MA_NOACTIVATE;
    case WM_NCHITTEST:
        return HTTRANSPARENT;
    }
    return DefWindowProcW(hwnd, message, wParam, lParam);
}

void RegisterLinkPreviewClass() {
    static bool done = false;
    if (done) return;
    done = true;
    WNDCLASSEXW c{sizeof(c)};
    c.lpfnWndProc = LinkPreviewProc;
    c.hInstance = GetModuleHandleW(nullptr);
    c.hCursor = LoadCursorW(nullptr, IDC_ARROW);
    c.lpszClassName = kLinkPreviewClass;
    RegisterClassExW(&c);
}

Gdiplus::Color ColorOf(uint32_t rgb, BYTE alpha = 255) {
    return Gdiplus::Color(alpha, static_cast<BYTE>((rgb >> 16) & 0xFF), static_cast<BYTE>((rgb >> 8) & 0xFF), static_cast<BYTE>(rgb & 0xFF));
}

// Typographic measuring, trailing spaces counted ("Open " runs into the address).
Gdiplus::REAL Width(Gdiplus::Graphics &g, const Gdiplus::Font &font, const std::wstring &text) {
    if (text.empty()) return 0;
    Gdiplus::StringFormat format(Gdiplus::StringFormat::GenericTypographic());
    format.SetFormatFlags(format.GetFormatFlags() | Gdiplus::StringFormatFlagsMeasureTrailingSpaces | Gdiplus::StringFormatFlagsNoWrap);
    Gdiplus::RectF box;
    g.MeasureString(text.c_str(), -1, &font, Gdiplus::PointF(0, 0), &format, &box);
    return box.Width;
}

// `text` cut from its middle with an ellipsis until it is at most `limit` wide (the Mac's
// byTruncatingMiddle).
std::wstring Middle(Gdiplus::Graphics &g, const Gdiplus::Font &font, const std::wstring &text, Gdiplus::REAL limit) {
    if (Width(g, font, text) <= limit) return text;
    size_t keep = text.size();
    while (keep > 1) {
        --keep;
        const size_t head = (keep + 1) / 2, tail = keep / 2;
        std::wstring cut = text.substr(0, head) + L"\u2026" + text.substr(text.size() - tail);
        if (Width(g, font, cut) <= limit) return cut;
    }
    return L"\u2026";
}

}  // namespace

extern "C" uintptr_t cra_link_preview_create(uintptr_t owner) {
    RegisterLinkPreviewClass();
    HWND hwnd = CreateWindowExW(WS_EX_LAYERED | WS_EX_TRANSPARENT | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW, kLinkPreviewClass, L"",
                                WS_POPUP, 0, 0, 1, 1, reinterpret_cast<HWND>(owner), nullptr, GetModuleHandleW(nullptr), nullptr);
    return reinterpret_cast<uintptr_t>(hwnd);
}

extern "C" void cra_link_preview_show(uintptr_t preview, int left, int bottom, double max_width, double scale, const char *lead,
                                      const char *emphasis, const char *trail, uint32_t fill, uint32_t dim, uint32_t bright) {
    HWND hwnd = reinterpret_cast<HWND>(preview);
    if (!hwnd || scale <= 0 || max_width <= 2 * kPadding) return;
    StartGdiplus();
    std::wstring parts[3] = {Wide(lead), Wide(emphasis), Wide(trail)};
    const uint32_t inks[3] = {dim, bright, dim};
    HDC screen = GetDC(nullptr);
    double width = 0;
    {
        Gdiplus::Graphics g(screen);
        Gdiplus::Font font(kFamily, static_cast<Gdiplus::REAL>(kFontSize), Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
        Gdiplus::REAL total = 0;
        for (const auto &p : parts) total += Width(g, font, p);
        const auto room = static_cast<Gdiplus::REAL>(max_width - 2 * kPadding);
        if (total > room) {
            // The address gives way: the bright one when a key names a click, else the plain one.
            std::wstring &address = parts[1].empty() ? parts[2] : parts[1];
            const Gdiplus::REAL others = total - Width(g, font, address);
            address = Middle(g, font, address, std::max<Gdiplus::REAL>(0, room - others));
            total = 0;
            for (const auto &p : parts) total += Width(g, font, p);
        }
        width = std::ceil(total) + 2 * kPadding;
    }
    const int w = static_cast<int>(std::ceil(width * scale)), h = static_cast<int>(std::ceil(kHeight * scale));
    BITMAPINFO info{};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = w;
    info.bmiHeader.biHeight = -h;
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void *bits = nullptr;
    HDC memory = CreateCompatibleDC(screen);
    HBITMAP dib = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    if (dib && bits) {
        HGDIOBJ old = SelectObject(memory, dib);
        {
            Gdiplus::Bitmap canvas(w, h, w * 4, PixelFormat32bppPARGB, static_cast<BYTE *>(bits));
            Gdiplus::Graphics g(&canvas);
            g.Clear(Gdiplus::Color(0, 0, 0, 0));
            g.SetSmoothingMode(Gdiplus::SmoothingModeAntiAlias);
            g.SetTextRenderingHint(Gdiplus::TextRenderingHintAntiAliasGridFit);
            g.ScaleTransform(static_cast<Gdiplus::REAL>(scale), static_cast<Gdiplus::REAL>(scale));
            const auto W = static_cast<Gdiplus::REAL>(width), H = static_cast<Gdiplus::REAL>(kHeight);
            const auto ring = static_cast<Gdiplus::REAL>(1 / scale);
            // The capsule, its rim one pixel inside the edge.
            Gdiplus::GraphicsPath capsule;
            const Gdiplus::REAL x0 = ring / 2, y0 = ring / 2, cw = W - ring, ch = H - ring, d = ch;
            capsule.AddArc(x0, y0, d, d, 90, 180);
            capsule.AddArc(x0 + cw - d, y0, d, d, 270, 180);
            capsule.CloseFigure();
            Gdiplus::SolidBrush body(ColorOf(fill));
            g.FillPath(&body, &capsule);
            Gdiplus::Pen rim(Gdiplus::Color(51, 255, 255, 255), ring);
            g.DrawPath(&rim, &capsule);
            Gdiplus::Font font(kFamily, static_cast<Gdiplus::REAL>(kFontSize), Gdiplus::FontStyleRegular, Gdiplus::UnitPixel);
            Gdiplus::StringFormat format(Gdiplus::StringFormat::GenericTypographic());
            format.SetFormatFlags(format.GetFormatFlags() | Gdiplus::StringFormatFlagsMeasureTrailingSpaces | Gdiplus::StringFormatFlagsNoWrap);
            format.SetLineAlignment(Gdiplus::StringAlignmentCenter);
            Gdiplus::REAL x = static_cast<Gdiplus::REAL>(kPadding);
            for (int i = 0; i < 3; ++i) {
                if (parts[i].empty()) continue;
                const Gdiplus::REAL pw = Width(g, font, parts[i]);
                Gdiplus::SolidBrush ink(ColorOf(inks[i]));
                g.DrawString(parts[i].c_str(), -1, &font, Gdiplus::RectF(x, 0, pw + 1, H), &format, &ink);
                x += pw;
            }
        }
        POINT origin{left, bottom - h}, zero{0, 0};
        SIZE size{w, h};
        BLENDFUNCTION blend{AC_SRC_OVER, 0, 255, AC_SRC_ALPHA};
        UpdateLayeredWindow(hwnd, screen, &origin, &size, memory, &zero, 0, &blend, ULW_ALPHA);
        SelectObject(memory, old);
        SetWindowPos(hwnd, HWND_TOP, origin.x, origin.y, w, h, SWP_NOACTIVATE | SWP_SHOWWINDOW);
    }
    if (dib) DeleteObject(dib);
    DeleteDC(memory);
    ReleaseDC(nullptr, screen);
}

extern "C" void cra_link_preview_hide(uintptr_t preview) {
    HWND hwnd = reinterpret_cast<HWND>(preview);
    if (hwnd && IsWindow(hwnd)) ShowWindow(hwnd, SW_HIDE);
}

extern "C" void cra_link_preview_destroy(uintptr_t preview) {
    HWND hwnd = reinterpret_cast<HWND>(preview);
    if (hwnd && IsWindow(hwnd)) DestroyWindow(hwnd);
}
