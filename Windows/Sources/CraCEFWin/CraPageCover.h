// The window behind cra_browser_cover (CraPageCover.cpp).
#pragma once

#include <windows.h>

/// A picture of the page window `page` as it is on screen now, in a window just above it; nothing
/// readable on screen, a plain `fallback` (0xRRGGBB, -1 for none). Null when the page isn't on
/// screen or there's nothing to show. DestroyWindow takes it away.
HWND CraPageCoverCreate(HWND page, int fallback);

/// A plain window in `color` at `x, y`, `width` x `height` in `parent`, just above `page` (null: Chromium has made none
/// yet, and it goes in front). `canvas` is the one from the last call, moved there; null makes it. The mouse goes
/// through it. Null when it could not be made.
HWND CraPageCanvasPlace(HWND canvas, HWND parent, HWND page, int x, int y, int width, int height, COLORREF color);

/// Whether `canvas` still lies over `page`: Chromium shows a new page's window by itself, some time after making it, and
/// that puts it on top.
bool CraPageCanvasCovers(HWND canvas, HWND page);

/// Where a hidden page `width` wide that has never been shown waits, in its parent's client area: left of all of it.
/// Chromium shows such a window for a moment whatever it was asked for.
int CraPageAside(int width);
