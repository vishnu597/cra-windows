// The Win32 helpers that need no CEF and no XAML, run for real (Windows/scripts/test-native.ps1):
//   call <CraPluginHost.exe>   one plugin call in the sandbox comes back
//   die  <CraPluginHost.exe>   ends itself the moment the host has started, as Cra can, after printing the host's id
//   fill                       cra_window_set_fill colours a white window and the window in it
//   canvas                     a new page's canvas lies over the page's white window, and moves with it
#include <windows.h>
#include <aclapi.h>
#include <sddl.h>
#include <userenv.h>

#include <cstdio>
#include <cstring>

static bool dies = false;

static BOOL StartAndMaybeDie(LPCWSTR app, LPWSTR command, LPSECURITY_ATTRIBUTES process, LPSECURITY_ATTRIBUTES thread, BOOL inherit,
                             DWORD flags, LPVOID environment, LPCWSTR folder, LPSTARTUPINFOW startup, LPPROCESS_INFORMATION info) {
    const BOOL started = CreateProcessW(app, command, process, thread, inherit, flags, environment, folder, startup, info);
    if (started && dies) {
        printf("%lu\n", static_cast<unsigned long>(info->dwProcessId));
        fflush(stdout);
        TerminateProcess(GetCurrentProcess(), 0);
    }
    return started;
}
#define CreateProcessW StartAndMaybeDie
#include "../../Sources/CraCEFWin/CraPluginHost.cpp"
#undef CreateProcessW
#include "../../Sources/CraCEFWin/CraPageCover.h"

static int Fails(const char *what) {
    printf("%s\n", what);
    return 1;
}

static int Call(const char *exe) {
    char error[512] = {};
    CraPluginHost *host = cra_plugin_host_start(exe, error, sizeof error);
    if (!host) return Fails(error);
    const char line[] = "{\"script\":\"return {add(i) { return i.n + 1; }};\",\"method\":\"add\",\"input\":{\"n\":41}}\n";
    if (!cra_plugin_host_write(host, line, sizeof line - 1)) return Fails("the host took no input");
    char *answer = nullptr;
    const long long length = cra_plugin_host_read_line(host, &answer, 1 << 20);
    const bool right = length > 0 && strstr(answer, "\"result\"") && strstr(answer, "42");
    if (!right) printf("the host answered %s (exit 0x%lX)\n", answer ? answer : "nothing", cra_plugin_host_exit_code(host));
    cra_plugin_host_free_line(answer);
    cra_plugin_host_close(host);
    return right ? 0 : 1;
}

/// The colour `window` erases its background with.
static COLORREF Erased(HWND window) {
    HDC screen = GetDC(nullptr), dc = CreateCompatibleDC(screen);
    HBITMAP bitmap = CreateCompatibleBitmap(screen, 50, 50);
    HGDIOBJ old = SelectObject(dc, bitmap);
    SendMessageW(window, WM_ERASEBKGND, reinterpret_cast<WPARAM>(dc), 0);
    const COLORREF color = GetPixel(dc, 5, 5);
    SelectObject(dc, old);
    DeleteObject(bitmap);
    DeleteDC(dc);
    ReleaseDC(nullptr, screen);
    return color;
}

/// Whether `window`'s own surface is `color`, with no message loop running since it was shown.
static bool Shows(HWND window, COLORREF color) {
    HDC dc = GetDC(window);
    const COLORREF now = GetPixel(dc, 5, 5);
    ReleaseDC(window, dc);
    if (now != color) printf("shows %06lX, not %06lX. ", static_cast<unsigned long>(now), static_cast<unsigned long>(color));
    return now == color;
}

static int CanvasTest() {
    WNDCLASSW white = {};
    white.lpfnWndProc = DefWindowProcW;
    white.hInstance = GetModuleHandleW(nullptr);
    white.hbrBackground = static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH));
    white.lpszClassName = L"CraCanvasTest";
    RegisterClassW(&white);
    HWND window = CreateWindowExW(WS_EX_TOOLWINDOW, white.lpszClassName, L"", WS_POPUP | WS_CLIPCHILDREN, 0, 0, 200, 200, nullptr,
                                  nullptr, white.hInstance, nullptr);
    if (!window) return Fails("no test window");
    // Filled before it shows, and shown without a message loop, as the browser window is at launch.
    cra_window_set_fill(reinterpret_cast<uintptr_t>(window), 0x161C2F);
    ShowWindow(window, SW_SHOWNOACTIVATE);
    if (!Shows(window, RGB(0x16, 0x1C, 0x2F))) return Fails("the window isn't filled as it shows");
    // Before Chromium has made the page's window, then just above it once it has.
    HWND canvas = CraPageCanvasPlace(nullptr, window, nullptr, 0, 0, 100, 100, RGB(1, 2, 3));
    if (!canvas || !IsWindowVisible(canvas)) return Fails("no canvas");
    if (!Shows(canvas, RGB(1, 2, 3))) return Fails("the canvas isn't in its colour");
    HWND page = CreateWindowExW(0, white.lpszClassName, L"", WS_CHILD | WS_VISIBLE, 50, 0, 100, 100, window, nullptr, white.hInstance, nullptr);
    HWND over = CreateWindowExW(0, white.lpszClassName, L"", WS_CHILD | WS_VISIBLE, 0, 0, 10, 10, window, nullptr, white.hInstance, nullptr);
    if (!page || !over) return Fails("no test page");
    SetWindowPos(page, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
    SetWindowPos(over, HWND_TOP, 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE);
    if (CraPageCanvasPlace(canvas, window, page, 50, 0, 100, 100, RGB(1, 2, 3)) != canvas) return Fails("a second canvas was made");
    if (GetWindow(canvas, GW_HWNDNEXT) != page) return Fails("the canvas isn't just above the page");
    if (GetWindow(over, GW_HWNDNEXT) != canvas) return Fails("the canvas covers what floats over the page");
    RECT at;
    GetWindowRect(canvas, &at);
    MapWindowPoints(nullptr, window, reinterpret_cast<POINT *>(&at), 2);
    if (at.left != 50 || at.right != 150) return Fails("the canvas isn't in the page's place");
    if (SendMessageW(canvas, WM_NCHITTEST, 0, 0) != HTTRANSPARENT) return Fails("the canvas takes the mouse");
    DestroyWindow(window);
    return 0;
}

static int FillTest() {
    WNDCLASSW white = {};
    white.lpfnWndProc = DefWindowProcW;
    white.hInstance = GetModuleHandleW(nullptr);
    white.hbrBackground = static_cast<HBRUSH>(GetStockObject(WHITE_BRUSH));
    white.lpszClassName = L"CraFillTest";
    RegisterClassW(&white);
    HWND window = CreateWindowExW(0, white.lpszClassName, L"", WS_POPUP, 0, 0, 100, 100, nullptr, nullptr, white.hInstance, nullptr);
    HWND inner = CreateWindowExW(0, white.lpszClassName, L"", WS_CHILD | WS_VISIBLE, 0, 0, 100, 100, window, nullptr, white.hInstance, nullptr);
    if (!window || !inner) return Fails("no test window");
    if (Erased(window) != RGB(255, 255, 255)) return Fails("the test window isn't white to start with");
    const uintptr_t handle = reinterpret_cast<uintptr_t>(window);
    cra_window_set_fill(handle, 0x161C2F);
    if (Erased(window) != RGB(0x16, 0x1C, 0x2F)) return Fails("the window isn't filled");
    if (Erased(inner) != RGB(0x16, 0x1C, 0x2F)) return Fails("the window inside isn't filled");
    cra_window_set_fill(handle, 0x102030);  // again: a new colour, not a second hook
    if (Erased(inner) != RGB(0x10, 0x20, 0x30)) return Fails("the second colour isn't used");
    DestroyWindow(window);
    return IsWindow(inner) ? Fails("the window inside is still there") : 0;
}

int main(int argc, char **argv) {
    if (argc == 3 && !strcmp(argv[1], "call")) return Call(argv[2]);
    if (argc == 3 && !strcmp(argv[1], "die")) {
        dies = true;
        return Call(argv[2]) ? 1 : Fails("the host started without this process ending");
    }
    if (argc == 2 && !strcmp(argv[1], "fill")) return FillTest();
    if (argc == 2 && !strcmp(argv[1], "canvas")) return CanvasTest();
    return Fails("call <host>, die <host>, fill or canvas");
}
