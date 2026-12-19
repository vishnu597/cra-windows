// Images for the Windows shell's XAML: favicons decoded from the PNG bytes Chromium hands over,
// and the downloads list's file thumbnails from Explorer (the Mac's Quick Look). Both come out
// as premultiplied BGRA, which is what a XAML WriteableBitmap holds.
//
// Plain Win32, COM and WIC; nothing here touches CEF. Any thread: each call sets up COM for
// itself and leaves the thread as it found it.
#include "CraCEFWin.h"

#include <windows.h>
#include <shellapi.h>
#include <shobjidl.h>
#include <commctrl.h>
#include <commoncontrols.h>
#include <wincodec.h>

#include <climits>
#include <cstdlib>
#include <cstring>
#include <string>

namespace {

// Spelled out here rather than linked from uuid.lib / windowscodecs.lib.
const CLSID kWICImagingFactory = {0xcacaf262, 0x9370, 0x4615, {0xa1, 0x3b, 0x9f, 0x55, 0x39, 0xda, 0x4c, 0x0a}};
const GUID kPixelFormat32bppPBGRA = {0x6fddc324, 0x4e03, 0x4bfe, {0xb1, 0x85, 0x3d, 0x77, 0x76, 0x8d, 0xc9, 0x10}};
const GUID kPixelFormat32bppBGRA = {0x6fddc324, 0x4e03, 0x4bfe, {0xb1, 0x85, 0x3d, 0x77, 0x76, 0x8d, 0xc9, 0x0f}};
const GUID kContainerFormatPng = {0x1b7cfaf4, 0x713f, 0x473c, {0xbb, 0xcd, 0x61, 0x37, 0x42, 0x5f, 0xae, 0xaf}};
const GUID kContainerFormatJpeg = {0x19e4a5aa, 0x5662, 0x4fc5, {0xa0, 0xc0, 0x17, 0x58, 0x02, 0x8e, 0x10, 0x57}};
const GUID kPixelFormat24bppBGR = {0x6fddc324, 0x4e03, 0x4bfe, {0xb1, 0x85, 0x3d, 0x77, 0x76, 0x8d, 0xc9, 0x0c}};

/// The largest side cra_image_decode keeps when asked for the natural size.
const UINT kMaxNaturalSide = 256;

std::wstring Wide(const char *utf8) {
    if (!utf8 || !*utf8) return std::wstring();
    int n = MultiByteToWideChar(CP_UTF8, 0, utf8, -1, nullptr, 0);
    std::wstring out(n > 0 ? n - 1 : 0, L'\0');
    if (n > 1) MultiByteToWideChar(CP_UTF8, 0, utf8, -1, out.data(), n);
    return out;
}

/// COM for the length of one call. The UI thread already has it (S_FALSE, or RPC_E_CHANGED_MODE
/// when it was set up multithreaded); either way COM is usable and only a success is undone.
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
    ~Com() {
        if (p) p->Release();
    }
    T *operator->() const { return p; }
    T **operator&() { return &p; }
    explicit operator bool() const { return p != nullptr; }
};

IWICImagingFactory *Factory() {
    IWICImagingFactory *factory = nullptr;
    CoCreateInstance(kWICImagingFactory, nullptr, CLSCTX_INPROC_SERVER, IID_PPV_ARGS(&factory));
    return factory;
}

/// `source` scaled to `width` × `height` (unchanged when 0) in premultiplied BGRA.
bool CopyOut(IWICImagingFactory *factory, IWICBitmapSource *source, UINT width, UINT height, CraImage *out) {
    UINT w = 0, h = 0;
    if (FAILED(source->GetSize(&w, &h)) || w == 0 || h == 0) return false;
    Com<IWICBitmapScaler> scaler;
    IWICBitmapSource *sized = source;
    if (width > 0 && height > 0 && (width != w || height != h)) {
        if (FAILED(factory->CreateBitmapScaler(&scaler)) ||
            FAILED(scaler->Initialize(source, width, height, WICBitmapInterpolationModeFant)))
            return false;
        sized = scaler.p;
        w = width;
        h = height;
    }
    Com<IWICFormatConverter> converter;
    if (FAILED(factory->CreateFormatConverter(&converter)) ||
        FAILED(converter->Initialize(sized, kPixelFormat32bppPBGRA, WICBitmapDitherTypeNone, nullptr, 0,
                                     WICBitmapPaletteTypeCustom)))
        return false;
    size_t bytes = size_t(w) * h * 4;
    auto *pixels = static_cast<uint8_t *>(malloc(bytes));
    if (!pixels) return false;
    if (FAILED(converter->CopyPixels(nullptr, w * 4, UINT(bytes), pixels))) {
        free(pixels);
        return false;
    }
    out->width = int32_t(w);
    out->height = int32_t(h);
    out->pixels = pixels;
    return true;
}

/// A shell HBITMAP (32 bpp, premultiplied where it has alpha) read top-down.
bool CopyOut(HBITMAP bitmap, CraImage *out) {
    BITMAP info = {};
    if (!GetObjectW(bitmap, sizeof info, &info) || info.bmWidth <= 0 || info.bmHeight == 0) return false;
    int w = info.bmWidth, h = info.bmHeight < 0 ? -info.bmHeight : info.bmHeight;
    BITMAPINFO header = {};
    header.bmiHeader.biSize = sizeof header.bmiHeader;
    header.bmiHeader.biWidth = w;
    header.bmiHeader.biHeight = -h;  // top-down
    header.bmiHeader.biPlanes = 1;
    header.bmiHeader.biBitCount = 32;
    header.bmiHeader.biCompression = BI_RGB;
    size_t bytes = size_t(w) * h * 4;
    auto *pixels = static_cast<uint8_t *>(malloc(bytes));
    if (!pixels) return false;
    HDC dc = GetDC(nullptr);
    int rows = GetDIBits(dc, bitmap, 0, UINT(h), pixels, &header, DIB_RGB_COLORS);
    ReleaseDC(nullptr, dc);
    if (rows != h) {
        free(pixels);
        return false;
    }
    // A photo's thumbnail can come with every alpha byte 0: it is opaque.
    bool anyAlpha = false;
    for (size_t i = 3; i < bytes && !anyAlpha; i += 4) anyAlpha = pixels[i] != 0;
    if (!anyAlpha)
        for (size_t i = 3; i < bytes; i += 4) pixels[i] = 255;
    out->width = w;
    out->height = h;
    out->pixels = pixels;
    return true;
}

/// Explorer's thumbnail (or, with SIIGBF_ICONONLY, icon) of a file that exists.
bool ShellItemImage(const std::wstring &path, int side, SIIGBF flags, CraImage *out) {
    Com<IShellItemImageFactory> item;
    if (FAILED(SHCreateItemFromParsingName(path.c_str(), nullptr, IID_PPV_ARGS(&item)))) return false;
    HBITMAP bitmap = nullptr;
    if (FAILED(item->GetImage(SIZE{side, side}, flags, &bitmap)) || !bitmap) return false;
    bool ok = CopyOut(bitmap, out);
    DeleteObject(bitmap);
    return ok;
}

/// The icon Explorer shows for files named like `path`, which needn't exist (a download that
/// is still running is "name.crdownload" on disk until it finishes).
bool TypeIcon(const std::wstring &path, int side, CraImage *out) {
    SHFILEINFOW info = {};
    if (!SHGetFileInfoW(path.c_str(), FILE_ATTRIBUTE_NORMAL, &info, sizeof info,
                        SHGFI_SYSICONINDEX | SHGFI_USEFILEATTRIBUTES))
        return false;
    Com<IImageList> list;
    if (FAILED(SHGetImageList(side > 32 ? SHIL_EXTRALARGE : SHIL_LARGE, IID_PPV_ARGS(&list)))) return false;
    HICON icon = nullptr;
    if (FAILED(list->GetIcon(info.iIcon, ILD_TRANSPARENT, &icon)) || !icon) return false;
    bool ok = false;
    if (IWICImagingFactory *factory = Factory()) {
        Com<IWICBitmap> bitmap;
        if (SUCCEEDED(factory->CreateBitmapFromHICON(icon, &bitmap))) ok = CopyOut(factory, bitmap.p, 0, 0, out);
        factory->Release();
    }
    DestroyIcon(icon);
    return ok;
}

}  // namespace

extern "C" int cra_image_decode(const uint8_t *bytes, size_t length, int side, CraImage *out) {
    if (!bytes || length == 0 || length > UINT_MAX || !out) return 0;
    *out = CraImage{};
    ComScope com;
    IWICImagingFactory *factory = Factory();
    if (!factory) return 0;
    bool ok = false;
    Com<IWICStream> stream;
    Com<IWICBitmapDecoder> decoder;
    Com<IWICBitmapFrameDecode> frame;
    if (SUCCEEDED(factory->CreateStream(&stream)) &&
        SUCCEEDED(stream->InitializeFromMemory(const_cast<BYTE *>(bytes), DWORD(length))) &&
        SUCCEEDED(factory->CreateDecoderFromStream(stream.p, nullptr, WICDecodeMetadataCacheOnDemand, &decoder)) &&
        SUCCEEDED(decoder->GetFrame(0, &frame))) {
        UINT w = 0, h = 0;
        frame->GetSize(&w, &h);
        UINT tw = 0, th = 0;
        if (side > 0) {
            tw = th = UINT(side);
        } else if (w > kMaxNaturalSide || h > kMaxNaturalSide) {
            // Kept within kMaxNaturalSide, its shape kept.
            tw = w >= h ? kMaxNaturalSide : (w * kMaxNaturalSide + h / 2) / h;
            th = h >= w ? kMaxNaturalSide : (h * kMaxNaturalSide + w / 2) / w;
            if (tw == 0) tw = 1;
            if (th == 0) th = 1;
        }
        ok = CopyOut(factory, frame.p, tw, th, out);
    }
    factory->Release();
    return ok ? 1 : 0;
}

extern "C" int cra_image_decode_fit(const uint8_t *bytes, size_t length, int max_side, CraImage *out) {
    if (!bytes || length == 0 || length > UINT_MAX || max_side <= 0 || !out) return 0;
    *out = CraImage{};
    ComScope com;
    IWICImagingFactory *factory = Factory();
    if (!factory) return 0;
    bool ok = false;
    Com<IWICStream> stream;
    Com<IWICBitmapDecoder> decoder;
    Com<IWICBitmapFrameDecode> frame;
    if (SUCCEEDED(factory->CreateStream(&stream)) &&
        SUCCEEDED(stream->InitializeFromMemory(const_cast<BYTE *>(bytes), DWORD(length))) &&
        SUCCEEDED(factory->CreateDecoderFromStream(stream.p, nullptr, WICDecodeMetadataCacheOnDemand, &decoder)) &&
        SUCCEEDED(decoder->GetFrame(0, &frame))) {
        UINT w = 0, h = 0;
        frame->GetSize(&w, &h);
        const UINT most = UINT(max_side);
        UINT tw = 0, th = 0;
        if (w > most || h > most) {
            tw = w >= h ? most : UINT((unsigned long long)w * most / h);
            th = h >= w ? most : UINT((unsigned long long)h * most / w);
            if (tw == 0) tw = 1;
            if (th == 0) th = 1;
        }
        ok = CopyOut(factory, frame.p, tw, th, out);
    }
    factory->Release();
    return ok ? 1 : 0;
}

extern "C" uint8_t *cra_png_encode(const uint8_t *rgba, int width, int height, size_t *out_length) {
    if (out_length) *out_length = 0;
    if (!rgba || width <= 0 || height <= 0 || !out_length) return nullptr;
    const size_t stride = size_t(width) * 4, bytes = stride * size_t(height);
    if (bytes > UINT_MAX) return nullptr;
    // WIC's PNG encoder takes BGRA everywhere; RGBA only from Windows 8 on some builds.
    auto *bgra = static_cast<uint8_t *>(malloc(bytes));
    if (!bgra) return nullptr;
    for (size_t i = 0; i < bytes; i += 4) {
        bgra[i] = rgba[i + 2];
        bgra[i + 1] = rgba[i + 1];
        bgra[i + 2] = rgba[i];
        bgra[i + 3] = rgba[i + 3];
    }
    ComScope com;
    IWICImagingFactory *factory = Factory();
    uint8_t *result = nullptr;
    if (factory) {
        Com<IStream> stream;
        Com<IWICBitmapEncoder> encoder;
        Com<IWICBitmapFrameEncode> frame;
        WICPixelFormatGUID format = kPixelFormat32bppBGRA;
        if (SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) &&
            SUCCEEDED(factory->CreateEncoder(kContainerFormatPng, nullptr, &encoder)) &&
            SUCCEEDED(encoder->Initialize(stream.p, WICBitmapEncoderNoCache)) &&
            SUCCEEDED(encoder->CreateNewFrame(&frame, nullptr)) && SUCCEEDED(frame->Initialize(nullptr)) &&
            SUCCEEDED(frame->SetSize(UINT(width), UINT(height))) && SUCCEEDED(frame->SetPixelFormat(&format)) &&
            IsEqualGUID(format, kPixelFormat32bppBGRA) &&
            SUCCEEDED(frame->WritePixels(UINT(height), UINT(stride), UINT(bytes), bgra)) && SUCCEEDED(frame->Commit()) &&
            SUCCEEDED(encoder->Commit())) {
            HGLOBAL global = nullptr;
            STATSTG stat = {};
            if (SUCCEEDED(GetHGlobalFromStream(stream.p, &global)) && SUCCEEDED(stream->Stat(&stat, STATFLAG_NONAME))) {
                const size_t length = size_t(stat.cbSize.QuadPart);
                const void *data = GlobalLock(global);
                if (data && length > 0 && (result = static_cast<uint8_t *>(malloc(length)))) {
                    memcpy(result, data, length);
                    *out_length = length;
                }
                if (data) GlobalUnlock(global);
            }
        }
        factory->Release();
    }
    free(bgra);
    return result;
}

extern "C" int cra_shell_file_image(const char *path, int side, CraImage *out) {
    if (!path || !*path || side <= 0 || !out) return 0;
    *out = CraImage{};
    ComScope com;
    std::wstring file = Wide(path);
    if (GetFileAttributesW(file.c_str()) != INVALID_FILE_ATTRIBUTES) {
        // A picture's or document's preview when Explorer has one, else the file's own icon.
        if (ShellItemImage(file, side, SIIGBF_RESIZETOFIT, out)) return 1;
        if (ShellItemImage(file, side, SIIGBF_ICONONLY, out)) return 1;
    }
    return TypeIcon(file, side, out) ? 1 : 0;
}

extern "C" void cra_image_free(CraImage *image) {
    if (!image) return;
    free(image->pixels);
    *image = CraImage{};
}

extern "C" uintptr_t cra_icon_from_pixels(const uint8_t *bgra, int width, int height) {
    if (!bgra || width <= 0 || height <= 0 || width > 1024 || height > 1024) return 0;
    BITMAPINFO info = {};
    info.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
    info.bmiHeader.biWidth = width;
    info.bmiHeader.biHeight = -height;  // top-down, as CraImage is
    info.bmiHeader.biPlanes = 1;
    info.bmiHeader.biBitCount = 32;
    info.bmiHeader.biCompression = BI_RGB;
    void *bits = nullptr;
    HDC screen = GetDC(nullptr);
    HBITMAP color = CreateDIBSection(screen, &info, DIB_RGB_COLORS, &bits, nullptr, 0);
    ReleaseDC(nullptr, screen);
    if (!color || !bits) return 0;
    // An icon's colour bitmap holds straight alpha (Chromium's IconUtil does the same).
    uint8_t *out = static_cast<uint8_t *>(bits);
    const size_t count = size_t(width) * size_t(height) * 4;
    for (size_t i = 0; i < count; i += 4) {
        const uint8_t a = bgra[i + 3];
        for (int c = 0; c < 3; ++c) {
            const int v = a == 0 ? 0 : (bgra[i + c] * 255 + a / 2) / a;
            out[i + c] = uint8_t(v > 255 ? 255 : v);
        }
        out[i + 3] = a;
    }
    // The mask is unused with an alpha channel, but CreateIconIndirect needs one.
    std::string zeros(size_t((width + 15) / 16 * 2) * size_t(height), '\0');
    HBITMAP mask = CreateBitmap(width, height, 1, 1, zeros.data());
    ICONINFO icon = {};
    icon.fIcon = TRUE;
    icon.hbmColor = color;
    icon.hbmMask = mask;
    HICON made = mask ? CreateIconIndirect(&icon) : nullptr;
    DeleteObject(color);
    if (mask) DeleteObject(mask);
    return reinterpret_cast<uintptr_t>(made);
}

extern "C" void cra_icon_destroy(uintptr_t icon) {
    if (icon) DestroyIcon(reinterpret_cast<HICON>(icon));
}

extern "C" uint8_t *cra_jpeg_encode(const uint8_t *bgra, int width, int height, float quality, size_t *out_length) {
    if (out_length) *out_length = 0;
    if (!bgra || width <= 0 || height <= 0 || !out_length) return nullptr;
    const size_t stride = (size_t(width) * 3 + 3) & ~size_t(3), bytes = stride * size_t(height);
    if (bytes > UINT_MAX) return nullptr;
    // JPEG has no alpha: premultiplied BGRA laid on white, as 24-bit BGR rows (WIC's JPEG encoder's own format).
    auto *bgr = static_cast<uint8_t *>(calloc(bytes, 1));
    if (!bgr) return nullptr;
    for (int y = 0; y < height; y++) {
        const uint8_t *src = bgra + size_t(y) * size_t(width) * 4;
        uint8_t *dst = bgr + size_t(y) * stride;
        for (int x = 0; x < width; x++) {
            const uint8_t clear = uint8_t(255 - src[x * 4 + 3]);
            for (int c = 0; c < 3; c++) {
                const int v = int(src[x * 4 + c]) + clear;
                dst[x * 3 + c] = uint8_t(v > 255 ? 255 : v);
            }
        }
    }
    ComScope com;
    IWICImagingFactory *factory = Factory();
    uint8_t *result = nullptr;
    if (factory) {
        Com<IStream> stream;
        Com<IWICBitmapEncoder> encoder;
        Com<IWICBitmapFrameEncode> frame;
        Com<IPropertyBag2> options;
        WICPixelFormatGUID format = kPixelFormat24bppBGR;
        bool framed = SUCCEEDED(CreateStreamOnHGlobal(nullptr, TRUE, &stream)) &&
            SUCCEEDED(factory->CreateEncoder(kContainerFormatJpeg, nullptr, &encoder)) &&
            SUCCEEDED(encoder->Initialize(stream.p, WICBitmapEncoderNoCache)) &&
            SUCCEEDED(encoder->CreateNewFrame(&frame, &options));
        if (framed && options.p) {
            PROPBAG2 name = {};
            name.dwType = PROPBAG2_TYPE_DATA;
            name.vt = VT_R4;
            name.pstrName = const_cast<LPOLESTR>(L"ImageQuality");
            // Zeroed by hand: VariantInit lives in oleaut32, which the bridge doesn't link.
            VARIANT value = {};
            value.vt = VT_R4;
            value.fltVal = quality < 0 ? 0.0f : quality > 1 ? 1.0f : quality;
            options->Write(1, &name, &value);
        }
        if (framed && SUCCEEDED(frame->Initialize(options.p)) &&
            SUCCEEDED(frame->SetSize(UINT(width), UINT(height))) && SUCCEEDED(frame->SetPixelFormat(&format)) &&
            IsEqualGUID(format, kPixelFormat24bppBGR) &&
            SUCCEEDED(frame->WritePixels(UINT(height), UINT(stride), UINT(bytes), bgr)) && SUCCEEDED(frame->Commit()) &&
            SUCCEEDED(encoder->Commit())) {
            HGLOBAL global = nullptr;
            STATSTG stat = {};
            if (SUCCEEDED(GetHGlobalFromStream(stream.p, &global)) && SUCCEEDED(stream->Stat(&stat, STATFLAG_NONAME))) {
                const size_t length = size_t(stat.cbSize.QuadPart);
                const void *data = GlobalLock(global);
                if (data && length > 0 && (result = static_cast<uint8_t *>(malloc(length)))) {
                    memcpy(result, data, length);
                    *out_length = length;
                }
                if (data) GlobalUnlock(global);
            }
        }
        factory->Release();
    }
    free(bgr);
    return result;
}
