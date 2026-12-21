// The window behind cra_browser_cover (CraPageCover.cpp).
#pragma once

#include <windows.h>

/// A picture of the page window `page` as it is on screen now, in a window just above it; nothing
/// readable on screen, a plain `fallback` (0xRRGGBB, -1 for none). Null when the page isn't on
/// screen or there's nothing to show. DestroyWindow takes it away.
HWND CraPageCoverCreate(HWND page, int fallback);
