// What fetching a site's icon needs of Windows (CraCEFWin.h): its file decoded by WIC or, for an SVG, drawn by
// Direct2D, and the addresses a host resolves to, so a public page's icons are never asked of the local
// network (CraCore SiteIcon.mayConnect). Nothing here touches CEF. Any thread.
#include "CraCEFWin.h"

// Before windows.h, which would bring in the older winsock.h.
#include <winsock2.h>
#include <ws2tcpip.h>

#include <windows.h>
#include <d2d1_3.h>
#include <d2d1svg.h>
#include <wincodec.h>

#include <climits>
#include <cstdlib>
#include <cstring>
#include <string>

namespace {

const CLSID kWICImagingFactory = {0xcacaf262, 0x9370, 0x4615, {0xa1, 0x3b, 0x9f, 0x55, 0x39, 0xda, 0x4c, 0x0a}};
const GUID kPixelFormat32bppPBGRA = {0x6fddc324, 0x4e03, 0x4bfe, {0xb1, 0x85, 0x3d, 0x77, 0x76, 0x8d, 0xc9, 0x10}};

/// The largest side an icon may claim (the Mac's FaviconCache.largestSource).
const UINT kLargestSource = 1024;

struct ComScope {
    HRESULT hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED | COINIT_DISABLE_OLE1DDE);
    ~ComScope() {
        if (SUCCEEDED(hr)) CoUninitialize();
    }
};

/// A COM pointer released on scope exit.
template <typename T>
struct Com {
    T *p = nullptr;
    Com() = default;
    Com(const Com &) = delete;
    Com &operator=(const Com &) = delete;
    ~Com() {
        if (p) p->Release();
    }
    T *operator->() const { return p; }
    T **operator&() { return &p; }
    explicit operator bool() const { return p != nullptr; }
};

/// `source`, already premultiplied BGRA, copied into `out`.
bool CopyOut(IWICBitmapSource *source, CraImage *out) {
    UINT w = 0, h = 0;
    if (FAILED(source->GetSize(&w, &h)) || w == 0 || h == 0) return false;
    const size_t bytes = size_t(w) * h * 4;
    auto *pixels = static_cast<uint8_t *>(malloc(bytes));
    if (!pixels) return false;
    if (FAILED(source->CopyPixels(nullptr, w * 4, UINT(bytes), pixels))) {
        free(pixels);
        return false;
    }
    out->width = int32_t(w);
    out->height = int32_t(h);
    out->pixels = pixels;
    return true;
}

/// An SVG without a viewBox is drawn at its own width and height, cut off at the square: they become its
/// viewBox. Its size is then the square's, so it fills it whatever it declares.
bool FitSquare(ID2D1SvgDocument *document, float side) {
    Com<ID2D1SvgElement> root;
    document->GetRoot(&root);
    if (!root) return false;
    if (!root->IsAttributeSpecified(L"viewBox", nullptr)) {
        D2D1_SVG_LENGTH w = {}, h = {};
        if (SUCCEEDED(root->GetAttributeValue(L"width", D2D1_SVG_ATTRIBUTE_POD_TYPE_LENGTH, &w, sizeof w)) &&
            SUCCEEDED(root->GetAttributeValue(L"height", D2D1_SVG_ATTRIBUTE_POD_TYPE_LENGTH, &h, sizeof h)) && w.units == D2D1_SVG_LENGTH_UNITS_NUMBER && h.units == D2D1_SVG_LENGTH_UNITS_NUMBER && w.value > 0 && h.value > 0) {
            const D2D1_SVG_VIEWBOX box = {0, 0, w.value, h.value};
            if (FAILED(root->SetAttributeValue(L"viewBox", D2D1_SVG_ATTRIBUTE_POD_TYPE_VIEWBOX, &box, sizeof box))) return false;
        }
    }
    const D2D1_SVG_LENGTH length = {side, D2D1_SVG_LENGTH_UNITS_NUMBER};
    return SUCCEEDED(root->SetAttributeValue(L"width", D2D1_SVG_ATTRIBUTE_POD_TYPE_LENGTH, &length, sizeof length)) &&
           SUCCEEDED(root->SetAttributeValue(L"height", D2D1_SVG_ATTRIBUTE_POD_TYPE_LENGTH, &length, sizeof length));
}

}  // namespace

extern "C" int cra_site_icon_decode(const uint8_t *bytes, size_t length, int max_side, CraImage *out) {
    if (!bytes || length == 0 || length > UINT_MAX || max_side <= 0 || !out) return 0;
    *out = CraImage{};
    ComScope com;
    Com<IWICImagingFactory> factory;
    if (FAILED(CoCreateInstance(kWICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory)))) return 0;
    Com<IWICStream> stream;
    Com<IWICBitmapDecoder> decoder;
    UINT frames = 0;
    if (FAILED(factory->CreateStream(&stream)) ||
        FAILED(stream->InitializeFromMemory(const_cast<BYTE *>(bytes), DWORD(length))) ||
        FAILED(factory->CreateDecoderFromStream(stream.p, nullptr, WICDecodeMetadataCacheOnDemand, &decoder)) ||
        FAILED(decoder->GetFrameCount(&frames)))
        return 0;
    UINT best = 0, width = 0, height = 0;
    for (UINT i = 0; i < frames; i++) {
        Com<IWICBitmapFrameDecode> frame;
        UINT w = 0, h = 0;
        if (FAILED(decoder->GetFrame(i, &frame)) || FAILED(frame->GetSize(&w, &h))) continue;
        if (w == 0 || h == 0 || w > kLargestSource || h > kLargestSource || w <= width) continue;
        best = i;
        width = w;
        height = h;
    }
    if (width == 0) return 0;
    Com<IWICBitmapFrameDecode> frame;
    Com<IWICFormatConverter> converter;
    // Converted before it is scaled: a scaler can't blend a palette's indexes.
    if (FAILED(decoder->GetFrame(best, &frame)) || FAILED(factory->CreateFormatConverter(&converter)) ||
        FAILED(converter->Initialize(frame.p, kPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, nullptr, 0,
                                     WICBitmapPaletteTypeCustom)))
        return 0;
    const UINT most = UINT(max_side);
    if (width <= most && height <= most) return CopyOut(converter.p, out) ? 1 : 0;
    UINT tw = width >= height ? most : width * most / height;
    UINT th = height >= width ? most : height * most / width;
    if (tw == 0) tw = 1;
    if (th == 0) th = 1;
    Com<IWICBitmapScaler> scaler;
    if (FAILED(factory->CreateBitmapScaler(&scaler)) ||
        FAILED(scaler->Initialize(converter.p, tw, th, WICBitmapInterpolationModeFant)))
        return 0;
    return CopyOut(scaler.p, out) ? 1 : 0;
}

extern "C" int cra_svg_render(const uint8_t *bytes, size_t length, int side, CraImage *out) {
    if (!bytes || length == 0 || length > UINT_MAX || side <= 0 || side > 512 || !out) return 0;
    *out = CraImage{};
    ComScope com;
    Com<IWICImagingFactory> factory;
    Com<IWICBitmap> bitmap;
    Com<IWICStream> stream;
    if (FAILED(CoCreateInstance(kWICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory))) ||
        FAILED(factory->CreateBitmap(UINT(side), UINT(side), kPixelFormat32bppPBGRA, WICBitmapCacheOnLoad, &bitmap)) ||
        FAILED(factory->CreateStream(&stream)) ||
        FAILED(stream->InitializeFromMemory(const_cast<BYTE *>(bytes), DWORD(length))))
        return 0;
    Com<ID2D1Factory> d2d;
    if (FAILED(D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, __uuidof(ID2D1Factory), nullptr,
                                 reinterpret_cast<void **>(&d2d))))
        return 0;
    const D2D1_RENDER_TARGET_PROPERTIES props = D2D1::RenderTargetProperties(
        D2D1_RENDER_TARGET_TYPE_SOFTWARE, D2D1::PixelFormat(DXGI_FORMAT_B8G8R8A8_UNORM, D2D1_ALPHA_MODE_PREMULTIPLIED), 96, 96);
    Com<ID2D1RenderTarget> target;
    Com<ID2D1DeviceContext5> context;  // SVG since Windows 10 1703
    Com<ID2D1SvgDocument> document;
    if (FAILED(d2d->CreateWicBitmapRenderTarget(bitmap.p, props, &target)) ||
        FAILED(target->QueryInterface(IID_PPV_ARGS(&context))) ||
        FAILED(context->CreateSvgDocument(stream.p, D2D1::SizeF(FLOAT(side), FLOAT(side)), &document)) ||
        !FitSquare(document.p, FLOAT(side)))
        return 0;
    context->BeginDraw();
    context->Clear(D2D1::ColorF(0, 0, 0, 0));
    context->DrawSvgDocument(document.p);
    if (FAILED(context->EndDraw())) return 0;
    return CopyOut(bitmap.p, out) ? 1 : 0;
}

extern "C" char *cra_host_addresses(const char *host) {
    if (!host || !*host) return nullptr;
    // Once for the process, and never cleaned up: Chromium and Foundation use sockets too.
    static const bool started = [] {
        WSADATA data;
        return WSAStartup(MAKEWORD(2, 2), &data) == 0;
    }();
    if (!started) return nullptr;
    addrinfo hints = {};
    hints.ai_socktype = SOCK_STREAM;
    addrinfo *list = nullptr;
    if (getaddrinfo(host, nullptr, &hints, &list) != 0) return nullptr;
    std::string lines;
    for (addrinfo *a = list; a; a = a->ai_next) {
        char name[NI_MAXHOST] = {};
        if (getnameinfo(a->ai_addr, socklen_t(a->ai_addrlen), name, sizeof name, nullptr, 0, NI_NUMERICHOST) != 0) continue;
        if (!lines.empty()) lines += '\n';
        lines += name;
    }
    freeaddrinfo(list);
    auto *out = static_cast<char *>(malloc(lines.size() + 1));
    if (out) memcpy(out, lines.c_str(), lines.size() + 1);
    return out;
}
