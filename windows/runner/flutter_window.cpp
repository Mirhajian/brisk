#include "flutter_window.h"

#include <dwmapi.h>
#include <flutter_windows.h>
#include <knownfolders.h>
#include <mmsystem.h>
#include <objbase.h>
#include <shlobj.h>
#include <windowsx.h>

#include <algorithm>
#include <atomic>
#include <climits>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <cwchar>
#include <mutex>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#pragma warning(push, 0)
#include <flutter_webrtc/flutter_web_r_t_c_plugin.h>
#include <flutter_webrtc.h>
#pragma warning(pop)

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr const char kNativeChannelName[] = "io.github.mirhajian.brisk/native";
constexpr const char kMiniPanelChannelName[] = "io.github.mirhajian.brisk/mini_panel";
constexpr UINT kTrayIconId = 1;
constexpr UINT kTrayMenuOpenId = 40001;
constexpr UINT kTrayMenuQuitId = 40002;
constexpr const wchar_t kRunRegistryKey[] =
    L"Software\\Microsoft\\Windows\\CurrentVersion\\Run";
constexpr const wchar_t kRunRegistryValue[] = L"Brisk";
constexpr const wchar_t kScreenCaptureSettingsUri[] =
    L"ms-settings:privacy-graphicscaptureprogrammatic";
constexpr const wchar_t kMiniWindowClassName[] = L"BRISK_FLOATING_MINI_CALL_HUD";

// DWM attributes using numeric constants to avoid Windows 10/11 SDK collisions.
constexpr DWORD kDwmwaUseImmersiveDarkMode = 20;
constexpr DWORD kDwmwaWindowCornerPreference = 33;
constexpr DWORD kDwmwcpRound = 2;

// Logical dimensions (96 DPI) for the floating call HUD (16:9 video friendly).
constexpr int kMiniLogicalWidth = 304;
constexpr int kMiniLogicalHeight = 188;
constexpr int kMiniEdgeMargin = 16;
constexpr int kMiniSnapThreshold = 48;
constexpr UINT kMiniFrameReadyMessage = WM_APP + 2;
constexpr ULONGLONG kMiniFrameMinIntervalMs = 30;  // ~33 fps cap

void RotateBgra32(const uint8_t* src, int src_w, int src_h, int rotation_deg,
                  std::vector<uint8_t>* dst, int* dst_w, int* dst_h) {
  if (rotation_deg == 90) {
    *dst_w = src_h;
    *dst_h = src_w;
    dst->resize(static_cast<size_t>(*dst_w) * static_cast<size_t>(*dst_h) * 4u);
    const auto* sp = reinterpret_cast<const uint32_t*>(src);
    auto* dp = reinterpret_cast<uint32_t*>(dst->data());
    for (int y = 0; y < src_h; ++y) {
      for (int x = 0; x < src_w; ++x) {
        const int nx = src_h - 1 - y;
        const int ny = x;
        dp[ny * (*dst_w) + nx] = sp[y * src_w + x];
      }
    }
    return;
  }
  if (rotation_deg == 180) {
    *dst_w = src_w;
    *dst_h = src_h;
    dst->resize(static_cast<size_t>(src_w) * static_cast<size_t>(src_h) * 4u);
    const auto* sp = reinterpret_cast<const uint32_t*>(src);
    auto* dp = reinterpret_cast<uint32_t*>(dst->data());
    const int total = src_w * src_h;
    for (int i = 0; i < total; ++i) {
      dp[total - 1 - i] = sp[i];
    }
    return;
  }
  if (rotation_deg == 270) {
    *dst_w = src_h;
    *dst_h = src_w;
    dst->resize(static_cast<size_t>(*dst_w) * static_cast<size_t>(*dst_h) * 4u);
    const auto* sp = reinterpret_cast<const uint32_t*>(src);
    auto* dp = reinterpret_cast<uint32_t*>(dst->data());
    for (int y = 0; y < src_h; ++y) {
      for (int x = 0; x < src_w; ++x) {
        const int nx = y;
        const int ny = src_w - 1 - x;
        dp[ny * (*dst_w) + nx] = sp[y * src_w + x];
      }
    }
    return;
  }
  *dst_w = src_w;
  *dst_h = src_h;
  dst->assign(src, src + static_cast<size_t>(src_w) * static_cast<size_t>(src_h) * 4u);
}

void DrawBgraAspectFill(HDC hdc, const RECT& dst, const uint8_t* bgra,
                        int src_w, int src_h, bool mirror_x) noexcept {
  const int dst_w = dst.right - dst.left;
  const int dst_h = dst.bottom - dst.top;
  if (bgra == nullptr || src_w <= 0 || src_h <= 0 || dst_w <= 0 || dst_h <= 0) {
    return;
  }

  // Center-crop source rectangle to match destination aspect ratio (cover).
  const double src_aspect =
      static_cast<double>(src_w) / static_cast<double>(src_h);
  const double dst_aspect =
      static_cast<double>(dst_w) / static_cast<double>(dst_h);
  int crop_x = 0;
  int crop_y = 0;
  int crop_w = src_w;
  int crop_h = src_h;
  if (src_aspect > dst_aspect) {
    crop_w = (std::max)(1, static_cast<int>(std::lround(src_h * dst_aspect)));
    if (crop_w > src_w) crop_w = src_w;
    crop_x = (src_w - crop_w) / 2;
  } else if (src_aspect < dst_aspect) {
    crop_h = (std::max)(1, static_cast<int>(std::lround(src_w / dst_aspect)));
    if (crop_h > src_h) crop_h = src_h;
    crop_y = (src_h - crop_h) / 2;
  }

  BITMAPINFO bmi{};
  bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
  bmi.bmiHeader.biWidth = src_w;
  bmi.bmiHeader.biHeight = -src_h;  // Top-down BGRA32 DIB
  bmi.bmiHeader.biPlanes = 1;
  bmi.bmiHeader.biBitCount = 32;
  bmi.bmiHeader.biCompression = BI_RGB;

  const int old_mode = ::SetStretchBltMode(hdc, HALFTONE);
  ::SetBrushOrgEx(hdc, 0, 0, nullptr);
  const int draw_x = mirror_x ? (dst.left + dst_w) : dst.left;
  const int draw_w = mirror_x ? -dst_w : dst_w;
  // For top-down DIBs with StretchDIBits, ySrc is measured from top when
  // biHeight < 0 on modern Windows; pass src_y directly.
  ::StretchDIBits(hdc, draw_x, dst.top, draw_w, dst_h, crop_x, crop_y, crop_w,
                  crop_h, bgra, &bmi, DIB_RGB_COLORS, SRCCOPY);
  ::SetStretchBltMode(hdc, old_mode);
}

std::wstring FirstDisplayInitial(const std::wstring& title) {
  for (wchar_t ch : title) {
    if (ch != L' ' && ch != L'\t' && ch != L'@' && ch != L'#') {
      return std::wstring(1, ch);
    }
  }
  return L"B";
}

int ScalePx(int dip, double scale) noexcept {
  return static_cast<int>(std::lround(static_cast<double>(dip) * scale));
}

bool PointInRect(const RECT& r, int x, int y) noexcept {
  return x >= r.left && x < r.right && y >= r.top && y < r.bottom;
}

void ApplyMiniDwmChrome(HWND hwnd) noexcept {
  if (hwnd == nullptr) {
    return;
  }
  BOOL dark = TRUE;
  ::DwmSetWindowAttribute(hwnd, kDwmwaUseImmersiveDarkMode, &dark,
                          static_cast<DWORD>(sizeof(dark)));
  DWORD corner_pref = kDwmwcpRound;
  ::DwmSetWindowAttribute(hwnd, kDwmwaWindowCornerPreference, &corner_pref,
                          static_cast<DWORD>(sizeof(corner_pref)));
}

void FillRoundRect(HDC hdc, const RECT& rect, int radius, COLORREF fill,
                   COLORREF border, int border_width) noexcept {
  HBRUSH brush = ::CreateSolidBrush(fill);
  HPEN pen = border_width > 0
                 ? ::CreatePen(PS_SOLID, border_width, border)
                 : static_cast<HPEN>(::GetStockObject(NULL_PEN));
  HGDIOBJ old_brush = ::SelectObject(hdc, brush);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  ::RoundRect(hdc, rect.left, rect.top, rect.right, rect.bottom, radius * 2,
              radius * 2);
  ::SelectObject(hdc, old_pen);
  ::SelectObject(hdc, old_brush);
  if (border_width > 0) {
    ::DeleteObject(pen);
  }
  ::DeleteObject(brush);
}

void FillCircle(HDC hdc, const RECT& rect, COLORREF fill, COLORREF border,
                int border_width) noexcept {
  HBRUSH brush = ::CreateSolidBrush(fill);
  HPEN pen = border_width > 0
                 ? ::CreatePen(PS_SOLID, border_width, border)
                 : static_cast<HPEN>(::GetStockObject(NULL_PEN));
  HGDIOBJ old_brush = ::SelectObject(hdc, brush);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  ::Ellipse(hdc, rect.left, rect.top, rect.right, rect.bottom);
  ::SelectObject(hdc, old_pen);
  ::SelectObject(hdc, old_brush);
  if (border_width > 0) {
    ::DeleteObject(pen);
  }
  ::DeleteObject(brush);
}

void DrawSlash(HDC hdc, const RECT& rect, int stroke, COLORREF color) noexcept {
  const int inset_x = (rect.right - rect.left) / 4;
  const int inset_y = (rect.bottom - rect.top) / 4;
  HPEN pen = ::CreatePen(PS_SOLID, stroke, color);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  ::MoveToEx(hdc, rect.left + inset_x, rect.top + inset_y, nullptr);
  ::LineTo(hdc, rect.right - inset_x, rect.bottom - inset_y);
  ::SelectObject(hdc, old_pen);
  ::DeleteObject(pen);
}

void DrawMicGlyph(HDC hdc, const RECT& r, double scale, bool muted) noexcept {
  const int cx = (r.left + r.right) / 2;
  const int cy = (r.top + r.bottom) / 2;
  const int stroke = (std::max)(1, ScalePx(2, scale));
  const int cap_w = ScalePx(6, scale);
  const int cap_h = ScalePx(9, scale);
  const COLORREF fg = RGB(248, 250, 252);

  HPEN pen = ::CreatePen(PS_SOLID, stroke, fg);
  HBRUSH brush = ::CreateSolidBrush(fg);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  HGDIOBJ old_brush = ::SelectObject(hdc, brush);

  // Capsule head
  ::RoundRect(hdc, cx - cap_w / 2, cy - cap_h + ScalePx(2, scale),
              cx + cap_w / 2, cy + ScalePx(2, scale), cap_w, cap_w);

  // Cradle arc + stand
  ::SelectObject(hdc, ::GetStockObject(NULL_BRUSH));
  const int arc_r = ScalePx(5, scale);
  ::Arc(hdc, cx - arc_r, cy - arc_r + ScalePx(1, scale), cx + arc_r,
        cy + arc_r + ScalePx(1, scale), cx - arc_r, cy + ScalePx(1, scale),
        cx + arc_r, cy + ScalePx(1, scale));
  ::MoveToEx(hdc, cx, cy + arc_r + ScalePx(1, scale), nullptr);
  ::LineTo(hdc, cx, cy + arc_r + ScalePx(4, scale));
  ::MoveToEx(hdc, cx - ScalePx(3, scale), cy + arc_r + ScalePx(4, scale),
             nullptr);
  ::LineTo(hdc, cx + ScalePx(4, scale), cy + arc_r + ScalePx(4, scale));

  ::SelectObject(hdc, old_brush);
  ::SelectObject(hdc, old_pen);
  ::DeleteObject(brush);
  ::DeleteObject(pen);

  if (muted) {
    DrawSlash(hdc, r, stroke, fg);
  }
}

void DrawCameraGlyph(HDC hdc, const RECT& r, double scale,
                     bool camera_on) noexcept {
  const int cx = (r.left + r.right) / 2;
  const int cy = (r.top + r.bottom) / 2;
  const int stroke = (std::max)(1, ScalePx(2, scale));
  const COLORREF fg = RGB(248, 250, 252);

  HPEN pen = ::CreatePen(PS_SOLID, stroke, fg);
  HBRUSH brush = ::CreateSolidBrush(fg);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  HGDIOBJ old_brush = ::SelectObject(hdc, brush);

  // Camera body
  const int body_l = cx - ScalePx(7, scale);
  const int body_t = cy - ScalePx(5, scale);
  const int body_r = cx + ScalePx(2, scale);
  const int body_b = cy + ScalePx(5, scale);
  ::RoundRect(hdc, body_l, body_t, body_r, body_b, ScalePx(3, scale),
              ScalePx(3, scale));

  // Lens triangle
  POINT lens[3] = {
      {body_r + ScalePx(1, scale), cy},
      {cx + ScalePx(7, scale), cy - ScalePx(4, scale)},
      {cx + ScalePx(7, scale), cy + ScalePx(4, scale)},
  };
  ::Polygon(hdc, lens, 3);

  ::SelectObject(hdc, old_brush);
  ::SelectObject(hdc, old_pen);
  ::DeleteObject(brush);
  ::DeleteObject(pen);

  if (!camera_on) {
    DrawSlash(hdc, r, stroke, fg);
  }
}

void DrawHangUpGlyph(HDC hdc, const RECT& r, double scale) noexcept {
  const int cx = (r.left + r.right) / 2;
  const int cy = (r.top + r.bottom) / 2;
  const int stroke = (std::max)(2, ScalePx(2, scale));
  const COLORREF fg = RGB(255, 255, 255);

  HPEN pen = ::CreatePen(PS_SOLID, stroke, fg);
  HBRUSH brush = ::CreateSolidBrush(fg);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  HGDIOBJ old_brush = ::SelectObject(hdc, brush);

  // Handset bridge
  ::RoundRect(hdc, cx - ScalePx(8, scale), cy - ScalePx(2, scale),
              cx + ScalePx(8, scale), cy + ScalePx(1, scale), ScalePx(3, scale),
              ScalePx(3, scale));
  // Left & right earpieces turned down
  ::RoundRect(hdc, cx - ScalePx(8, scale), cy - ScalePx(1, scale),
              cx - ScalePx(4, scale), cy + ScalePx(4, scale), ScalePx(2, scale),
              ScalePx(2, scale));
  ::RoundRect(hdc, cx + ScalePx(4, scale), cy - ScalePx(1, scale),
              cx + ScalePx(8, scale), cy + ScalePx(4, scale), ScalePx(2, scale),
              ScalePx(2, scale));

  ::SelectObject(hdc, old_brush);
  ::SelectObject(hdc, old_pen);
  ::DeleteObject(brush);
  ::DeleteObject(pen);
}

void DrawPinGlyph(HDC hdc, const RECT& r, double scale, bool pinned) noexcept {
  const int cx = (r.left + r.right) / 2;
  const int cy = (r.top + r.bottom) / 2;
  const int stroke = (std::max)(1, ScalePx(2, scale));
  const COLORREF fg = pinned ? RGB(255, 255, 255) : RGB(148, 163, 184);

  HPEN pen = ::CreatePen(PS_SOLID, stroke, fg);
  HBRUSH brush = ::CreateSolidBrush(fg);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);
  HGDIOBJ old_brush = ::SelectObject(hdc, brush);

  // Pin head bar + body + needle
  ::RoundRect(hdc, cx - ScalePx(3, scale), cy - ScalePx(6, scale),
              cx + ScalePx(4, scale), cy - ScalePx(1, scale), ScalePx(2, scale),
              ScalePx(2, scale));
  ::MoveToEx(hdc, cx - ScalePx(5, scale), cy, nullptr);
  ::LineTo(hdc, cx + ScalePx(5, scale), cy);
  ::MoveToEx(hdc, cx, cy, nullptr);
  ::LineTo(hdc, cx, cy + ScalePx(6, scale));

  ::SelectObject(hdc, old_brush);
  ::SelectObject(hdc, old_pen);
  ::DeleteObject(brush);
  ::DeleteObject(pen);

  if (!pinned) {
    DrawSlash(hdc, r, (std::max)(1, ScalePx(1, scale)), fg);
  }
}

void DrawReturnGlyph(HDC hdc, const RECT& r, double scale) noexcept {
  const int cx = (r.left + r.right) / 2;
  const int cy = (r.top + r.bottom) / 2;
  const int d = ScalePx(4, scale);
  const int head = ScalePx(3, scale);
  const int stroke = (std::max)(1, ScalePx(2, scale));
  const COLORREF fg = RGB(226, 232, 240);

  HPEN pen = ::CreatePen(PS_SOLID, stroke, fg);
  HGDIOBJ old_pen = ::SelectObject(hdc, pen);

  // Diagonal shaft
  ::MoveToEx(hdc, cx - d, cy + d, nullptr);
  ::LineTo(hdc, cx + d, cy - d);
  // Top-right arrow corner
  ::MoveToEx(hdc, cx + d - head, cy - d, nullptr);
  ::LineTo(hdc, cx + d, cy - d);
  ::LineTo(hdc, cx + d, cy - d + head);
  // Bottom-left arrow corner
  ::MoveToEx(hdc, cx - d + head, cy + d, nullptr);
  ::LineTo(hdc, cx - d, cy + d);
  ::LineTo(hdc, cx - d, cy + d - head);

  ::SelectObject(hdc, old_pen);
  ::DeleteObject(pen);
}

std::wstring Utf8ToWide(const std::string& input) {
  if (input.empty() || input.size() > static_cast<size_t>(INT_MAX)) {
    return {};
  }
  const int input_len = static_cast<int>(input.size());
  const int needed =
      ::MultiByteToWideChar(CP_UTF8, 0, input.data(), input_len, nullptr, 0);
  if (needed <= 0) {
    return {};
  }
  std::wstring output(static_cast<size_t>(needed), L'\0');
  const int written = ::MultiByteToWideChar(CP_UTF8, 0, input.data(), input_len,
                                            output.data(), needed);
  if (written <= 0) {
    return {};
  }
  return output;
}

std::string WideToUtf8(const std::wstring& input) {
  if (input.empty() || input.size() > static_cast<size_t>(INT_MAX)) {
    return {};
  }
  const int input_len = static_cast<int>(input.size());
  const int needed = ::WideCharToMultiByte(CP_UTF8, 0, input.data(), input_len,
                                           nullptr, 0, nullptr, nullptr);
  if (needed <= 0) {
    return {};
  }
  std::string output(static_cast<size_t>(needed), '\0');
  const int written = ::WideCharToMultiByte(CP_UTF8, 0, input.data(), input_len,
                                            output.data(), needed, nullptr,
                                            nullptr);
  if (written <= 0) {
    return {};
  }
  return output;
}

std::wstring ToLowerAscii(std::wstring value) {
  for (wchar_t& ch : value) {
    if (ch >= L'A' && ch <= L'Z') {
      ch = static_cast<wchar_t>(ch - L'A' + L'a');
    }
  }
  return value;
}

bool EndsWithWavExtension(const std::wstring& name) {
  if (name.size() < 4) {
    return false;
  }
  return ToLowerAscii(name.substr(name.size() - 4)) == L".wav";
}

bool PathExists(const std::wstring& path) {
  return ::GetFileAttributesW(path.c_str()) != INVALID_FILE_ATTRIBUTES;
}

bool FileExists(const std::wstring& path) {
  const DWORD attrs = ::GetFileAttributesW(path.c_str());
  return attrs != INVALID_FILE_ATTRIBUTES &&
         (attrs & FILE_ATTRIBUTE_DIRECTORY) == 0;
}

std::wstring GetExecutableDirectory() {
  DWORD capacity = MAX_PATH;
  while (capacity <= 32768) {
    std::wstring buffer(capacity, L'\0');
    const DWORD length =
        ::GetModuleFileNameW(nullptr, buffer.data(), capacity);
    if (length == 0) {
      return {};
    }
    if (length < capacity) {
      buffer.resize(length);
      const size_t slash = buffer.find_last_of(L"\\/");
      if (slash == std::wstring::npos) {
        return {};
      }
      return buffer.substr(0, slash);
    }
    capacity *= 2;
  }
  return {};
}

std::wstring SanitizeSoundFilename(const std::wstring& raw) {
  std::wstring base = raw;
  const size_t slash = base.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    base = base.substr(slash + 1);
  }
  std::wstring clean;
  clean.reserve(base.size() + 4);
  for (wchar_t ch : base) {
    if ((ch >= L'a' && ch <= L'z') || (ch >= L'A' && ch <= L'Z') ||
        (ch >= L'0' && ch <= L'9') || ch == L'_' || ch == L'-' ||
        ch == L'.') {
      clean.push_back(ch);
    }
  }
  size_t dots = clean.find(L"..");
  while (dots != std::wstring::npos) {
    clean.erase(dots, 2);
    dots = clean.find(L"..");
  }
  while (!clean.empty() && (clean.front() == L'.' || clean.back() == L'.')) {
    if (clean.front() == L'.') {
      clean.erase(clean.begin());
    } else {
      clean.pop_back();
    }
  }
  if (clean.empty()) {
    return {};
  }
  if (!EndsWithWavExtension(clean)) {
    clean += L".wav";
  }
  return clean;
}

bool IsReservedWindowsName(const std::wstring& filename) {
  const size_t dot = filename.find(L'.');
  const std::wstring stem =
      ToLowerAscii(dot == std::wstring::npos ? filename : filename.substr(0, dot));
  if (stem == L"con" || stem == L"prn" || stem == L"aux" || stem == L"nul") {
    return true;
  }
  if (stem.size() == 4 &&
      (stem.compare(0, 3, L"com") == 0 || stem.compare(0, 3, L"lpt") == 0) &&
      stem[3] >= L'1' && stem[3] <= L'9') {
    return true;
  }
  return false;
}

std::wstring SanitizeWindowsFilename(const std::wstring& raw) {
  std::wstring base = raw;
  const size_t slash = base.find_last_of(L"\\/");
  if (slash != std::wstring::npos) {
    base = base.substr(slash + 1);
  }
  std::wstring clean;
  clean.reserve(base.size());
  for (wchar_t ch : base) {
    const bool invalid = ch < 0x20 || ch == L'<' || ch == L'>' ||
                         ch == L':' || ch == L'"' || ch == L'/' ||
                         ch == L'\\' || ch == L'|' || ch == L'?' ||
                         ch == L'*';
    clean.push_back(invalid ? L'_' : ch);
  }
  while (!clean.empty() && (clean.front() == L' ' || clean.front() == L'\t')) {
    clean.erase(clean.begin());
  }
  while (!clean.empty() &&
         (clean.back() == L' ' || clean.back() == L'\t' ||
          clean.back() == L'.')) {
    clean.pop_back();
  }
  if (clean.empty() || clean == L"." || clean == L"..") {
    return L"brisk_download.bin";
  }
  if (IsReservedWindowsName(clean)) {
    clean.insert(clean.begin(), L'_');
  }
  return clean;
}

std::wstring UniqueFilePath(const std::wstring& directory,
                            const std::wstring& filename) {
  const std::wstring separator =
      (!directory.empty() &&
       (directory.back() == L'\\' || directory.back() == L'/'))
          ? L""
          : L"\\";
  const std::wstring base_path = directory + separator + filename;
  if (!PathExists(base_path)) {
    return base_path;
  }
  const size_t dot = filename.find_last_of(L'.');
  const bool has_ext = dot != std::wstring::npos && dot > 0;
  const std::wstring stem = has_ext ? filename.substr(0, dot) : filename;
  const std::wstring ext = has_ext ? filename.substr(dot) : L"";
  for (int index = 1; index < 1000; ++index) {
    const std::wstring candidate = directory + separator + stem + L" (" +
                                   std::to_wstring(index) + L")" + ext;
    if (!PathExists(candidate)) {
      return candidate;
    }
  }
  return directory + separator + stem + L"_" +
         std::to_wstring(::GetTickCount64()) + ext;
}

const flutter::EncodableMap* GetArgsMap(const flutter::EncodableValue* args) {
  if (args == nullptr) {
    return nullptr;
  }
  return std::get_if<flutter::EncodableMap>(args);
}

std::optional<std::string> GetStringArg(const flutter::EncodableMap* map,
                                        const char* key) {
  if (map == nullptr || key == nullptr) {
    return std::nullopt;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return std::nullopt;
  }
  if (const auto* value = std::get_if<std::string>(&it->second)) {
    return *value;
  }
  return std::nullopt;
}

std::optional<bool> GetBoolArg(const flutter::EncodableMap* map,
                               const char* key) {
  if (map == nullptr || key == nullptr) {
    return std::nullopt;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return std::nullopt;
  }
  if (const auto* value = std::get_if<bool>(&it->second)) {
    return *value;
  }
  return std::nullopt;
}

const std::vector<uint8_t>* GetBytesArg(const flutter::EncodableMap* map,
                                        const char* key) {
  if (map == nullptr || key == nullptr) {
    return nullptr;
  }
  const auto it = map->find(flutter::EncodableValue(key));
  if (it == map->end()) {
    return nullptr;
  }
  return std::get_if<std::vector<uint8_t>>(&it->second);
}

bool PlayBundledSound(const std::string& raw_name, bool loop) {
  const std::wstring sanitized = SanitizeSoundFilename(Utf8ToWide(raw_name));
  if (sanitized.empty()) {
    return false;
  }
  const std::wstring exe_dir = GetExecutableDirectory();
  if (exe_dir.empty()) {
    return false;
  }
  const std::wstring full_path =
      exe_dir + L"\\data\\flutter_assets\\assets\\sounds\\" + sanitized;
  if (!FileExists(full_path)) {
    return false;
  }
  DWORD flags = SND_FILENAME | SND_ASYNC | SND_NODEFAULT;
  if (loop) {
    flags |= SND_LOOP;
  }
  return ::PlaySoundW(full_path.c_str(), nullptr, flags) != FALSE;
}

bool WriteBytesToFile(const std::wstring& path,
                      const std::vector<uint8_t>& bytes) {
  HANDLE file = ::CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr,
                              CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
  if (file == INVALID_HANDLE_VALUE) {
    return false;
  }
  constexpr size_t kMaxChunk = 64u * 1024u * 1024u;
  size_t offset = 0;
  bool ok = true;
  while (offset < bytes.size()) {
    const size_t remaining = bytes.size() - offset;
    const DWORD chunk = static_cast<DWORD>((std::min)(remaining, kMaxChunk));
    DWORD written = 0;
    if (::WriteFile(file, bytes.data() + offset, chunk, &written, nullptr) ==
            FALSE ||
        written == 0) {
      ok = false;
      break;
    }
    offset += written;
  }
  ::CloseHandle(file);
  if (!ok) {
    ::DeleteFileW(path.c_str());
  }
  return ok;
}

}  // namespace

class FlutterWindow::MiniVideoSink
    : public libwebrtc::RTCVideoRenderer<
          libwebrtc::scoped_refptr<libwebrtc::RTCVideoFrame>> {
 public:
  MiniVideoSink() = default;
  ~MiniVideoSink() override { Detach(); }

  void SetTargetWindow(HWND hwnd) noexcept {
    target_hwnd_.store(hwnd, std::memory_order_release);
  }

  bool Attach(const std::string& track_id) noexcept {
    if (track_id.empty()) {
      Detach();
      return false;
    }
    if (track_.get() != nullptr && track_id_ == track_id) {
      return true;
    }
    Detach();
    auto* webrtc = FlutterWebRTCPluginSharedInstance();
    if (webrtc == nullptr) {
      return false;
    }
    libwebrtc::scoped_refptr<libwebrtc::RTCMediaTrack> media_track =
        webrtc->MediaTrackForId(track_id);
    if (media_track.get() == nullptr) {
      return false;
    }
    auto* video_track =
        static_cast<libwebrtc::RTCVideoTrack*>(media_track.get());
    track_ = media_track;
    video_track_ = video_track;
    track_id_ = track_id;
    video_track_->AddRenderer(this);
    return true;
  }

  void Detach() noexcept {
    if (video_track_ != nullptr) {
      video_track_->RemoveRenderer(this);
      video_track_ = nullptr;
    }
    track_ = nullptr;
    track_id_.clear();
    {
      std::lock_guard<std::mutex> lock(frame_mutex_);
      bgra_.clear();
      width_ = 0;
      height_ = 0;
      has_frame_ = false;
    }
    paint_posted_.store(false, std::memory_order_release);
  }

  void OnFrame(
      libwebrtc::scoped_refptr<libwebrtc::RTCVideoFrame> frame) override {
    if (frame.get() == nullptr) {
      return;
    }
    const ULONGLONG now = ::GetTickCount64();
    if (now - last_frame_tick_ < kMiniFrameMinIntervalMs) {
      return;
    }
    const int src_w = frame->width();
    const int src_h = frame->height();
    if (src_w <= 0 || src_h <= 0 || src_w > 4096 || src_h > 4096) {
      return;
    }
    last_frame_tick_ = now;

    const size_t byte_count =
        static_cast<size_t>(src_w) * static_cast<size_t>(src_h) * 4u;
    if (convert_scratch_.size() != byte_count) {
      convert_scratch_.resize(byte_count);
    }
    // libwebrtc's kARGB maps to little-endian [B, G, R, A] in memory,
    // matching Win32 32-bit BI_RGB top-down DIBs for StretchDIBits.
    frame->ConvertToARGB(libwebrtc::RTCVideoFrame::Type::kARGB,
                         convert_scratch_.data(), 0, src_w, src_h);

    const int rot = static_cast<int>(frame->rotation());
    int out_w = src_w;
    int out_h = src_h;
    if (rot == 90 || rot == 180 || rot == 270) {
      RotateBgra32(convert_scratch_.data(), src_w, src_h, rot, &rotate_scratch_,
                   &out_w, &out_h);
    }

    {
      std::lock_guard<std::mutex> lock(frame_mutex_);
      if (rot == 90 || rot == 180 || rot == 270) {
        bgra_.swap(rotate_scratch_);
      } else {
        bgra_.swap(convert_scratch_);
      }
      width_ = out_w;
      height_ = out_h;
      has_frame_ = true;
    }

    HWND hwnd = target_hwnd_.load(std::memory_order_acquire);
    if (hwnd != nullptr &&
        !paint_posted_.exchange(true, std::memory_order_acq_rel)) {
      ::PostMessageW(hwnd, kMiniFrameReadyMessage, 0, 0);
    }
  }

  void ClearPaintPosted() noexcept {
    paint_posted_.store(false, std::memory_order_release);
  }

  bool CopyLatestFrame(std::vector<uint8_t>* out_bgra, int* out_w,
                       int* out_h) noexcept {
    std::lock_guard<std::mutex> lock(frame_mutex_);
    if (!has_frame_ || width_ <= 0 || height_ <= 0 || bgra_.empty()) {
      return false;
    }
    *out_bgra = bgra_;
    *out_w = width_;
    *out_h = height_;
    return true;
  }

 private:
  std::atomic<HWND> target_hwnd_{nullptr};
  std::atomic<bool> paint_posted_{false};
  ULONGLONG last_frame_tick_ = 0;

  // Accessed on UI thread only during Attach/Detach.
  libwebrtc::scoped_refptr<libwebrtc::RTCMediaTrack> track_;
  libwebrtc::RTCVideoTrack* video_track_ = nullptr;
  std::string track_id_;

  // Scratch buffers used exclusively on libwebrtc's OnFrame thread.
  std::vector<uint8_t> convert_scratch_;
  std::vector<uint8_t> rotate_scratch_;

  // Shared latest frame read by PaintMiniWindow on the UI thread.
  std::mutex frame_mutex_;
  std::vector<uint8_t> bgra_;
  int width_ = 0;
  int height_ = 0;
  bool has_frame_ = false;
};

FlutterWindow::FlutterWindow(const flutter::DartProject& project)
    : project_(project) {}

FlutterWindow::~FlutterWindow() {}

bool FlutterWindow::OnCreate() {
  if (!Win32Window::OnCreate()) {
    return false;
  }

  RECT frame = GetClientArea();

  // The size here must match the window dimensions to avoid unnecessary surface
  // creation / destruction in the startup path.
  flutter_controller_ = std::make_unique<flutter::FlutterViewController>(
      frame.right - frame.left, frame.bottom - frame.top, project_);
  // Ensure that basic setup of the controller was successful.
  if (!flutter_controller_->engine() || !flutter_controller_->view()) {
    return false;
  }
  RegisterPlugins(flutter_controller_->engine());
  RegisterMethodChannels();
  SetChildContent(flutter_controller_->view()->GetNativeWindow());
  if (close_to_tray_enabled_) {
    EnsureTrayIcon();
  }

  flutter_controller_->engine()->SetNextFrameCallback([&]() {
    this->Show();
  });

  // Flutter can complete the first frame before the "show window" callback is
  // registered. The following call ensures a frame is pending to ensure the
  // window is shown. It is a no-op if the first frame hasn't completed yet.
  flutter_controller_->ForceRedraw();

  return true;
}

void FlutterWindow::OnDestroy() {
  SetKeepScreenAwake(false);
  DestroyMiniWindow();
  RemoveTrayIcon();

  if (native_channel_) {
    native_channel_->SetMethodCallHandler(nullptr);
    native_channel_ = nullptr;
  }
  if (mini_panel_channel_) {
    mini_panel_channel_->SetMethodCallHandler(nullptr);
    mini_panel_channel_ = nullptr;
  }
  if (flutter_controller_) {
    flutter_controller_ = nullptr;
  }

  Win32Window::OnDestroy();
}

void FlutterWindow::RegisterMethodChannels() {
  auto* messenger = flutter_controller_->engine()->messenger();

  native_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kNativeChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  native_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleNativeMethodCall(call, std::move(result));
      });

  mini_panel_channel_ =
      std::make_unique<flutter::MethodChannel<flutter::EncodableValue>>(
          messenger, kMiniPanelChannelName,
          &flutter::StandardMethodCodec::GetInstance());
  mini_panel_channel_->SetMethodCallHandler(
      [this](const flutter::MethodCall<flutter::EncodableValue>& call,
             std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>>
                 result) {
        HandleMiniPanelMethodCall(call, std::move(result));
      });
}

void FlutterWindow::HandleNativeMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const flutter::EncodableMap* args = GetArgsMap(call.arguments());

  if (method == "playSound" || method == "playCallSound") {
    std::string raw_name;
    if (const auto asset = GetStringArg(args, "assetName")) {
      raw_name = *asset;
    } else if (const auto name = GetStringArg(args, "name")) {
      raw_name = *name;
    } else if (const auto file = GetStringArg(args, "file")) {
      raw_name = *file;
    }
    const bool loop = GetBoolArg(args, "loop").value_or(false);
    result->Success(flutter::EncodableValue(PlayBundledSound(raw_name, loop)));
    return;
  }

  if (method == "stopSound" || method == "stopCallAudio") {
    ::PlaySoundW(nullptr, nullptr, 0);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "requestNotificationPermission") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "showNotification" || method == "showMessageNotification" ||
      method == "showCallNotification") {
    const std::wstring title =
        Utf8ToWide(GetStringArg(args, "title").value_or("Brisk"));
    const std::wstring subtitle =
        Utf8ToWide(GetStringArg(args, "subtitle").value_or(""));
    const std::wstring body_raw =
        Utf8ToWide(GetStringArg(args, "body").value_or(""));
    std::wstring body = body_raw;
    if (!subtitle.empty() && subtitle != title) {
      body = body.empty() ? subtitle : (subtitle + L" \u2014 " + body);
    }
    const std::string room_id = GetStringArg(args, "roomId").value_or("");
    std::string account_user_id =
        GetStringArg(args, "accountUserId").value_or("");
    if (account_user_id.empty()) {
      account_user_id = GetStringArg(args, "accountId").value_or("");
    }
    const bool shown =
        ShowBalloonNotification(title, body, room_id, account_user_id);
    result->Success(flutter::EncodableValue(shown));
    return;
  }

  if (method == "clearNotifications" || method == "cancelNotification" ||
      method == "cancelCallNotifications") {
    last_notification_room_id_.clear();
    last_notification_account_id_.clear();
    if (tray_icon_added_) {
      tray_icon_.uFlags = NIF_INFO;
      tray_icon_.szInfoTitle[0] = L'\0';
      tray_icon_.szInfo[0] = L'\0';
      ::Shell_NotifyIconW(NIM_MODIFY, &tray_icon_);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setKeepScreenAwake") {
    const bool enabled = GetBoolArg(args, "enabled").value_or(false);
    SetKeepScreenAwake(enabled);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setProximityScreenOff") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "canEvaluateBiometrics" || method == "canUseBiometric" ||
      method == "authenticateBiometrics" || method == "authenticateBiometric") {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  if (method == "isWindowFocused") {
    result->Success(flutter::EncodableValue(ComputeWindowFocused()));
    return;
  }

  if (method == "setAppIcon" || method == "setBadgeCount") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setCloseToTray") {
    close_to_tray_enabled_ = GetBoolArg(args, "enabled").value_or(true);
    if (close_to_tray_enabled_) {
      EnsureTrayIcon();
      UpdateTrayTooltip();
    } else {
      RemoveTrayIcon();
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setTrayUnreadCount") {
    const auto* count_val = args ? [&]() -> const flutter::EncodableValue* {
      auto it = args->find(flutter::EncodableValue("count"));
      return it != args->end() ? &it->second : nullptr;
    }() : nullptr;
    int count = 0;
    if (count_val != nullptr) {
      if (const auto* i32 = std::get_if<int32_t>(count_val)) {
        count = *i32;
      } else if (const auto* i64 = std::get_if<int64_t>(count_val)) {
        count = static_cast<int>(*i64);
      }
    }
    tray_unread_count_ = count > 0 ? count : 0;
    UpdateTrayTooltip();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setLaunchAtLogin") {
    const bool enabled = GetBoolArg(args, "enabled").value_or(false);
    const bool ok = SetLaunchAtLogin(enabled);
    flutter::EncodableMap map;
    map[flutter::EncodableValue("enabled")] =
        flutter::EncodableValue(GetLaunchAtLogin());
    map[flutter::EncodableValue("status")] =
        flutter::EncodableValue(ok ? (enabled ? "enabled" : "notRegistered")
                                   : "error");
    result->Success(flutter::EncodableValue(std::move(map)));
    return;
  }

  if (method == "getLaunchAtLogin") {
    const bool enabled = GetLaunchAtLogin();
    flutter::EncodableMap map;
    map[flutter::EncodableValue("enabled")] = flutter::EncodableValue(enabled);
    map[flutter::EncodableValue("status")] =
        flutter::EncodableValue(enabled ? "enabled" : "notRegistered");
    result->Success(flutter::EncodableValue(std::move(map)));
    return;
  }

  if (method == "quitApp") {
    is_quitting_ = true;
    RemoveTrayIcon();
    if (HWND hwnd = GetHandle(); hwnd != nullptr) {
      ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setWindowAppearance") {
    std::optional<bool> dark = GetBoolArg(args, "dark");
    if (!dark.has_value()) {
      dark = GetBoolArg(args, "isDark");
    }
    if (!dark.has_value()) {
      std::optional<std::string> mode = GetStringArg(args, "appearance");
      if (!mode.has_value()) {
        mode = GetStringArg(args, "mode");
      }
      if (!mode.has_value()) {
        mode = GetStringArg(args, "theme");
      }
      if (mode.has_value()) {
        const std::wstring lower = ToLowerAscii(Utf8ToWide(*mode));
        if (lower == L"light") {
          dark = false;
        } else if (lower == L"dark") {
          dark = true;
        }
      }
    }
    if (dark.has_value()) {
      SetDarkMode(*dark);
    }
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "saveToDownloads" || method == "saveBytesToDownloads") {
    const std::vector<uint8_t>* bytes = GetBytesArg(args, "bytes");
    if (bytes == nullptr) {
      result->Error("invalid_args", "Missing bytes argument.");
      return;
    }
    PWSTR raw_downloads = nullptr;
    const HRESULT hr =
        ::SHGetKnownFolderPath(FOLDERID_Downloads, 0, nullptr, &raw_downloads);
    if (FAILED(hr) || raw_downloads == nullptr) {
      if (raw_downloads != nullptr) {
        ::CoTaskMemFree(raw_downloads);
      }
      result->Error("downloads_unavailable",
                    "Could not resolve Downloads directory.");
      return;
    }
    const std::wstring downloads_dir(raw_downloads);
    ::CoTaskMemFree(raw_downloads);

    const std::string raw_filename =
        GetStringArg(args, "filename").value_or("brisk_download.bin");
    const std::wstring safe_name =
        SanitizeWindowsFilename(Utf8ToWide(raw_filename));
    const std::wstring target_path = UniqueFilePath(downloads_dir, safe_name);
    if (!WriteBytesToFile(target_path, *bytes)) {
      result->Error("write_failed", "Could not write file to Downloads.");
      return;
    }
    result->Success(flutter::EncodableValue(WideToUtf8(target_path)));
    return;
  }

  if (method == "openScreenCaptureSettings") {
    ::ShellExecuteW(nullptr, L"open", kScreenCaptureSettingsUri, nullptr,
                    nullptr, SW_SHOWNORMAL);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  result->NotImplemented();
}

void FlutterWindow::HandleMiniPanelMethodCall(
    const flutter::MethodCall<flutter::EncodableValue>& call,
    std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result) {
  const std::string& method = call.method_name();
  const flutter::EncodableMap* args = GetArgsMap(call.arguments());

  if (method == "showMini") {
    ShowMiniWindow(args);
    result->Success(flutter::EncodableValue(mini_hwnd_ != nullptr));
    return;
  }

  if (method == "updateMini") {
    UpdateMiniWindow(args);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "hideMini") {
    HideMiniWindow();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "setAlwaysOnTop" || method == "setMiniPinned") {
    const bool enabled = GetBoolArg(args, "enabled").value_or(true);
    SetMiniAlwaysOnTop(enabled);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "updateMiniFrame" || method == "startScreenShareService" ||
      method == "stopScreenShareService" || method == "clearMiniFrame" ||
      method == "updateMiniLocalFrame" || method == "clearMiniLocalFrame" ||
      method == "startDrag") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "detachMiniVideo") {
    DetachMiniVideoTracks();
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "attachMiniVideo") {
    AttachMiniVideoTracks(args);
    result->Success(flutter::EncodableValue(true));
    return;
  }

  result->NotImplemented();
}

void FlutterWindow::SetKeepScreenAwake(bool enabled) noexcept {
  if (keep_screen_awake_ == enabled) {
    return;
  }
  keep_screen_awake_ = enabled;
  if (enabled) {
    ::SetThreadExecutionState(ES_CONTINUOUS | ES_DISPLAY_REQUIRED);
  } else {
    ::SetThreadExecutionState(ES_CONTINUOUS);
  }
}

double FlutterWindow::MiniScaleFactor(HWND hwnd) const noexcept {
  HMONITOR monitor = nullptr;
  if (hwnd != nullptr) {
    monitor = ::MonitorFromWindow(hwnd, MONITOR_DEFAULTTONEAREST);
  } else if (GetHandle() != nullptr) {
    monitor = ::MonitorFromWindow(GetHandle(), MONITOR_DEFAULTTONEAREST);
  } else {
    const POINT pt{0, 0};
    monitor = ::MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
  }
  const UINT dpi =
      monitor != nullptr ? FlutterDesktopGetDpiForMonitor(monitor) : 96;
  return dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;
}

bool FlutterWindow::EnsureMiniWindowClass() noexcept {
  if (mini_class_registered_) {
    return true;
  }
  WNDCLASSEXW wc{};
  wc.cbSize = sizeof(WNDCLASSEXW);
  wc.style = CS_HREDRAW | CS_VREDRAW | CS_DBLCLKS;
  wc.lpfnWndProc = FlutterWindow::MiniWndProc;
  wc.hInstance = ::GetModuleHandleW(nullptr);
  wc.hCursor = ::LoadCursorW(nullptr, IDC_ARROW);
  wc.lpszClassName = kMiniWindowClassName;
  if (::RegisterClassExW(&wc) == 0 &&
      ::GetLastError() != ERROR_CLASS_ALREADY_EXISTS) {
    return false;
  }
  mini_class_registered_ = true;
  return true;
}

bool FlutterWindow::EnsureMiniWindow() noexcept {
  if (mini_hwnd_ != nullptr && ::IsWindow(mini_hwnd_) != FALSE) {
    return true;
  }
  if (!EnsureMiniWindowClass()) {
    return false;
  }

  const double scale = MiniScaleFactor(nullptr);
  const int width = ScalePx(kMiniLogicalWidth, scale);
  const int height = ScalePx(kMiniLogicalHeight, scale);

  DWORD ex_style = WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE;
  if (mini_always_on_top_) {
    ex_style |= WS_EX_TOPMOST;
  }

  HWND hwnd = ::CreateWindowExW(
      ex_style, kMiniWindowClassName, L"Brisk Call",
      WS_POPUP | WS_CLIPCHILDREN | WS_CLIPSIBLINGS, 0, 0, width, height,
      nullptr, nullptr, ::GetModuleHandleW(nullptr), this);
  if (hwnd == nullptr) {
    return false;
  }

  mini_hwnd_ = hwnd;
  ApplyMiniDwmChrome(mini_hwnd_);
  LayoutMiniButtons(width, height, scale);
  PositionMiniWindowBottomRight();
  return true;
}

void FlutterWindow::ApplyMiniWindowState(const flutter::EncodableMap* args) {
  if (args == nullptr) {
    return;
  }
  if (const auto title = GetStringArg(args, "title")) {
    const std::wstring wtitle = Utf8ToWide(*title);
    mini_title_ = wtitle.empty() ? L"Active Call" : wtitle;
  }
  if (const auto subtitle = GetStringArg(args, "subtitle")) {
    mini_subtitle_ = Utf8ToWide(*subtitle);
  }
  if (const auto muted = GetBoolArg(args, "micMuted")) {
    mini_mic_muted_ = *muted;
  }
  if (const auto cam_on = GetBoolArg(args, "cameraOn")) {
    mini_camera_on_ = *cam_on;
  }
  if (const auto aot = GetBoolArg(args, "alwaysOnTop")) {
    mini_always_on_top_ = *aot;
  }
}

void FlutterWindow::ApplyMiniZOrder() noexcept {
  if (mini_hwnd_ == nullptr) {
    return;
  }
  ::SetWindowPos(mini_hwnd_,
                 mini_always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST, 0, 0, 0,
                 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE);
}

void FlutterWindow::PositionMiniWindowBottomRight() noexcept {
  if (mini_hwnd_ == nullptr) {
    return;
  }
  HWND ref = GetHandle() != nullptr ? GetHandle() : mini_hwnd_;
  HMONITOR monitor = ::MonitorFromWindow(ref, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (::GetMonitorInfoW(monitor, &mi) == FALSE) {
    return;
  }
  const double scale = MiniScaleFactor(ref);
  const int width = ScalePx(kMiniLogicalWidth, scale);
  const int height = ScalePx(kMiniLogicalHeight, scale);
  const int margin = ScalePx(kMiniEdgeMargin, scale);

  const int x =
      (std::max)(static_cast<int>(mi.rcWork.left) + margin,
                 static_cast<int>(mi.rcWork.right) - width - margin);
  const int y =
      (std::max)(static_cast<int>(mi.rcWork.top) + margin,
                 static_cast<int>(mi.rcWork.bottom) - height - margin);

  ::SetWindowPos(mini_hwnd_,
                 mini_always_on_top_ ? HWND_TOPMOST : HWND_NOTOPMOST, x, y,
                 width, height, SWP_NOACTIVATE);
  LayoutMiniButtons(width, height, scale);
  mini_has_positioned_ = true;
}

void FlutterWindow::SnapMiniWindowToMonitor() noexcept {
  if (mini_hwnd_ == nullptr) {
    return;
  }
  RECT rect{};
  if (::GetWindowRect(mini_hwnd_, &rect) == FALSE) {
    return;
  }
  HMONITOR monitor = ::MonitorFromRect(&rect, MONITOR_DEFAULTTONEAREST);
  MONITORINFO mi{};
  mi.cbSize = sizeof(MONITORINFO);
  if (::GetMonitorInfoW(monitor, &mi) == FALSE) {
    return;
  }
  const double scale = MiniScaleFactor(mini_hwnd_);
  const int width = rect.right - rect.left;
  const int height = rect.bottom - rect.top;
  const int margin = ScalePx(kMiniEdgeMargin, scale);
  const int snap = ScalePx(kMiniSnapThreshold, scale);

  const int min_x = static_cast<int>(mi.rcWork.left) + margin;
  const int max_x =
      (std::max)(min_x, static_cast<int>(mi.rcWork.right) - width - margin);
  const int min_y = static_cast<int>(mi.rcWork.top) + margin;
  const int max_y =
      (std::max)(min_y, static_cast<int>(mi.rcWork.bottom) - height - margin);

  int x = static_cast<int>(rect.left);
  int y = static_cast<int>(rect.top);

  if (std::abs(x - static_cast<int>(mi.rcWork.left)) < snap) {
    x = min_x;
  } else if (std::abs(static_cast<int>(mi.rcWork.right) - (x + width)) < snap) {
    x = max_x;
  }
  if (std::abs(y - static_cast<int>(mi.rcWork.top)) < snap) {
    y = min_y;
  } else if (std::abs(static_cast<int>(mi.rcWork.bottom) - (y + height)) <
             snap) {
    y = max_y;
  }

  x = (std::min)((std::max)(x, min_x), max_x);
  y = (std::min)((std::max)(y, min_y), max_y);

  ::SetWindowPos(mini_hwnd_, nullptr, x, y, 0, 0,
                 SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
}

void FlutterWindow::ShowMiniWindow(const flutter::EncodableMap* args) {
  ApplyMiniWindowState(args);
  if (!EnsureMiniWindow()) {
    return;
  }
  if (!mini_has_positioned_) {
    PositionMiniWindowBottomRight();
  } else {
    ApplyMiniZOrder();
  }
  ::ShowWindow(mini_hwnd_, SW_SHOWNOACTIVATE);
  ::InvalidateRect(mini_hwnd_, nullptr, FALSE);
}

void FlutterWindow::UpdateMiniWindow(const flutter::EncodableMap* args) {
  const bool prev_aot = mini_always_on_top_;
  ApplyMiniWindowState(args);
  if (mini_hwnd_ == nullptr || ::IsWindow(mini_hwnd_) == FALSE) {
    return;
  }
  if (prev_aot != mini_always_on_top_) {
    ApplyMiniZOrder();
  }
  ::InvalidateRect(mini_hwnd_, nullptr, FALSE);
}

void FlutterWindow::HideMiniWindow() noexcept {
  DetachMiniVideoTracks();
  if (mini_hwnd_ == nullptr) {
    return;
  }
  if (mini_dragging_) {
    mini_dragging_ = false;
    ::ReleaseCapture();
  }
  mini_hover_button_ = MiniButtonId::kNone;
  mini_pressed_button_ = MiniButtonId::kNone;
  ::ShowWindow(mini_hwnd_, SW_HIDE);
}

void FlutterWindow::SetMiniAlwaysOnTop(bool enabled) noexcept {
  mini_always_on_top_ = enabled;
  if (mini_hwnd_ != nullptr && ::IsWindow(mini_hwnd_) != FALSE) {
    ApplyMiniZOrder();
    ::InvalidateRect(mini_hwnd_, nullptr, FALSE);
  }
}

void FlutterWindow::DestroyMiniWindow() noexcept {
  DetachMiniVideoTracks();
  mini_remote_sink_.reset();
  mini_local_sink_.reset();
  if (mini_hwnd_ != nullptr) {
    HWND to_destroy = mini_hwnd_;
    mini_hwnd_ = nullptr;
    ::DestroyWindow(to_destroy);
  }
  if (mini_class_registered_) {
    ::UnregisterClassW(kMiniWindowClassName, ::GetModuleHandleW(nullptr));
    mini_class_registered_ = false;
  }
  mini_has_positioned_ = false;
  mini_dragging_ = false;
  mini_tracking_mouse_ = false;
  mini_hover_button_ = MiniButtonId::kNone;
  mini_pressed_button_ = MiniButtonId::kNone;
}

void FlutterWindow::AttachMiniVideoTracks(const flutter::EncodableMap* args) {
  if (!mini_remote_sink_) {
    mini_remote_sink_ = std::make_unique<MiniVideoSink>();
  }
  if (!mini_local_sink_) {
    mini_local_sink_ = std::make_unique<MiniVideoSink>();
  }
  mini_remote_sink_->SetTargetWindow(mini_hwnd_);
  mini_local_sink_->SetTargetWindow(mini_hwnd_);

  const bool want_remote = GetBoolArg(args, "wantRemote").value_or(false);
  const bool want_local = GetBoolArg(args, "wantLocal").value_or(false);
  const std::string remote_id = GetStringArg(args, "remoteTrackId").value_or("");
  const std::string local_id = GetStringArg(args, "localTrackId").value_or("");

  if (want_remote && !remote_id.empty()) {
    mini_remote_sink_->Attach(remote_id);
  } else {
    mini_remote_sink_->Detach();
  }

  if (want_local && !local_id.empty()) {
    mini_local_sink_->Attach(local_id);
  } else {
    mini_local_sink_->Detach();
  }

  if (mini_hwnd_ != nullptr && ::IsWindow(mini_hwnd_) != FALSE) {
    ::InvalidateRect(mini_hwnd_, nullptr, FALSE);
  }
}

void FlutterWindow::DetachMiniVideoTracks() noexcept {
  if (mini_remote_sink_) {
    mini_remote_sink_->Detach();
  }
  if (mini_local_sink_) {
    mini_local_sink_->Detach();
  }
  if (mini_hwnd_ != nullptr && ::IsWindow(mini_hwnd_) != FALSE) {
    ::InvalidateRect(mini_hwnd_, nullptr, FALSE);
  }
}

void FlutterWindow::LayoutMiniButtons(int width, int height,
                                      double scale) noexcept {
  const int top_btn = ScalePx(24, scale);
  const int top_gap = ScalePx(6, scale);
  const int top_pad = ScalePx(8, scale);
  const int top_y = ScalePx(7, scale);

  mini_btn_return_ = {width - top_pad - top_btn, top_y, width - top_pad,
                      top_y + top_btn};
  mini_btn_pin_ = {mini_btn_return_.left - top_gap - top_btn, top_y,
                   mini_btn_return_.left - top_gap, top_y + top_btn};

  const int btn_size = ScalePx(34, scale);
  const int btn_gap = ScalePx(14, scale);
  const int total_w = btn_size * 3 + btn_gap * 2;
  const int start_x = (width - total_w) / 2;
  const int btn_y = height - ScalePx(14, scale) - btn_size;

  mini_btn_mute_ = {start_x, btn_y, start_x + btn_size, btn_y + btn_size};
  mini_btn_camera_ = {mini_btn_mute_.right + btn_gap, btn_y,
                      mini_btn_mute_.right + btn_gap + btn_size,
                      btn_y + btn_size};
  mini_btn_hangup_ = {mini_btn_camera_.right + btn_gap, btn_y,
                      mini_btn_camera_.right + btn_gap + btn_size,
                      btn_y + btn_size};
}

FlutterWindow::MiniButtonId FlutterWindow::HitTestMiniButton(
    int x, int y) const noexcept {
  if (PointInRect(mini_btn_pin_, x, y)) {
    return MiniButtonId::kPin;
  }
  if (PointInRect(mini_btn_return_, x, y)) {
    return MiniButtonId::kReturn;
  }
  if (PointInRect(mini_btn_mute_, x, y)) {
    return MiniButtonId::kMute;
  }
  if (PointInRect(mini_btn_camera_, x, y)) {
    return MiniButtonId::kCamera;
  }
  if (PointInRect(mini_btn_hangup_, x, y)) {
    return MiniButtonId::kHangUp;
  }
  return MiniButtonId::kNone;
}

void FlutterWindow::EmitMiniPanelAction(const char* action) noexcept {
  if (!mini_panel_channel_ || action == nullptr) {
    return;
  }
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("action")] =
      flutter::EncodableValue(std::string(action));
  mini_panel_channel_->InvokeMethod(
      "onAction", std::make_unique<flutter::EncodableValue>(std::move(payload)));
}

void FlutterWindow::HandleMiniButtonClick(MiniButtonId button) noexcept {
  switch (button) {
    case MiniButtonId::kMute:
      EmitMiniPanelAction("mute");
      break;
    case MiniButtonId::kCamera:
      EmitMiniPanelAction("camera");
      break;
    case MiniButtonId::kHangUp:
      EmitMiniPanelAction("hangup");
      break;
    case MiniButtonId::kPin:
      SetMiniAlwaysOnTop(!mini_always_on_top_);
      EmitMiniPanelAction("pin");
      break;
    case MiniButtonId::kReturn: {
      HWND main_hwnd = GetHandle();
      if (main_hwnd != nullptr) {
        if (::IsIconic(main_hwnd) != FALSE) {
          ::ShowWindow(main_hwnd, SW_RESTORE);
        } else {
          ::ShowWindow(main_hwnd, SW_SHOW);
        }
        ::SetForegroundWindow(main_hwnd);
      }
      HideMiniWindow();
      EmitMiniPanelAction("return");
      break;
    }
    case MiniButtonId::kNone:
      break;
  }
}

void FlutterWindow::PaintMiniWindow(HWND hwnd) noexcept {
  PAINTSTRUCT ps{};
  HDC screen_dc = ::BeginPaint(hwnd, &ps);
  if (screen_dc == nullptr) {
    return;
  }

  RECT client{};
  ::GetClientRect(hwnd, &client);
  const int width = client.right - client.left;
  const int height = client.bottom - client.top;
  if (width <= 0 || height <= 0) {
    ::EndPaint(hwnd, &ps);
    return;
  }

  const double scale = MiniScaleFactor(hwnd);
  LayoutMiniButtons(width, height, scale);

  HDC mem_dc = ::CreateCompatibleDC(screen_dc);
  HBITMAP mem_bmp = ::CreateCompatibleBitmap(screen_dc, width, height);
  HGDIOBJ old_bmp = ::SelectObject(mem_dc, mem_bmp);

  // Dark Brisk surface (#0F172A) base background.
  HBRUSH bg_brush = ::CreateSolidBrush(RGB(15, 23, 42));
  ::FillRect(mem_dc, &client, bg_brush);
  ::DeleteObject(bg_brush);

  const int header_h = ScalePx(36, scale);
  const int pill_top = mini_btn_mute_.top - ScalePx(7, scale);

  // Copy latest remote/local video frames (if attached & producing frames).
  std::vector<uint8_t> remote_bgra;
  int remote_w = 0;
  int remote_h = 0;
  const bool has_remote_video =
      mini_remote_sink_ != nullptr &&
      mini_remote_sink_->CopyLatestFrame(&remote_bgra, &remote_w, &remote_h);

  std::vector<uint8_t> local_bgra;
  int local_w = 0;
  int local_h = 0;
  const bool has_local_video =
      mini_local_sink_ != nullptr &&
      mini_local_sink_->CopyLatestFrame(&local_bgra, &local_w, &local_h);

  if (has_remote_video) {
    DrawBgraAspectFill(mem_dc, client, remote_bgra.data(), remote_w, remote_h,
                       false);
  } else if (has_local_video) {
    DrawBgraAspectFill(mem_dc, client, local_bgra.data(), local_w, local_h,
                       true);
  }

  // Draw bottom-right local PiP tile when both remote and local video exist.
  if (has_remote_video && has_local_video) {
    const int pip_w = (std::max)(ScalePx(72, scale), (width * 28) / 100);
    const int pip_h = (std::max)(ScalePx(46, scale), (pip_w * 10) / 16);
    const int pip_margin = ScalePx(8, scale);
    RECT pip_rect{width - pip_margin - pip_w, pill_top - pip_margin - pip_h,
                  width - pip_margin, pill_top - pip_margin};
    if (pip_rect.top > header_h + ScalePx(4, scale)) {
      RECT pip_border{pip_rect.left - 1, pip_rect.top - 1, pip_rect.right + 1,
                      pip_rect.bottom + 1};
      HBRUSH pip_frame_brush = ::CreateSolidBrush(RGB(148, 163, 184));
      ::FillRect(mem_dc, &pip_border, pip_frame_brush);
      ::DeleteObject(pip_frame_brush);
      DrawBgraAspectFill(mem_dc, pip_rect, local_bgra.data(), local_w, local_h,
                         true);
    }
  }

  // Top header band (#141F36) stays legible over bright video frames.
  RECT header_rect{0, 0, width, header_h};
  HBRUSH header_brush = ::CreateSolidBrush(RGB(15, 23, 42));
  ::FillRect(mem_dc, &header_rect, header_brush);
  ::DeleteObject(header_brush);

  // Subtle divider below header.
  HPEN div_pen = ::CreatePen(PS_SOLID, 1, RGB(30, 41, 59));
  HGDIOBJ old_pen = ::SelectObject(mem_dc, div_pen);
  ::MoveToEx(mem_dc, 0, header_h, nullptr);
  ::LineTo(mem_dc, width, header_h);
  ::SelectObject(mem_dc, old_pen);
  ::DeleteObject(div_pen);

  // Outer 1px frame border (#334155).
  HPEN frame_pen = ::CreatePen(PS_SOLID, (std::max)(1, ScalePx(1, scale)),
                               RGB(51, 65, 85));
  old_pen = ::SelectObject(mem_dc, frame_pen);
  HGDIOBJ old_brush = ::SelectObject(mem_dc, ::GetStockObject(NULL_BRUSH));
  ::Rectangle(mem_dc, 0, 0, width, height);
  ::SelectObject(mem_dc, old_brush);
  ::SelectObject(mem_dc, old_pen);
  ::DeleteObject(frame_pen);

  // Live call status dot on top-left.
  const int dot_size = ScalePx(8, scale);
  const int dot_x = ScalePx(12, scale);
  const int dot_y = (header_h - dot_size) / 2;
  const RECT dot_rect{dot_x, dot_y, dot_x + dot_size, dot_y + dot_size};
  FillCircle(mem_dc, dot_rect, RGB(34, 197, 94), RGB(34, 197, 94), 0);

  // Title text.
  ::SetBkMode(mem_dc, TRANSPARENT);
  HFONT title_font = ::CreateFontW(
      -ScalePx(13, scale), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
      DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
      CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
  HGDIOBJ old_font = ::SelectObject(mem_dc, title_font);
  ::SetTextColor(mem_dc, RGB(248, 250, 252));
  RECT title_rect{dot_rect.right + ScalePx(8, scale), 0,
                  mini_btn_pin_.left - ScalePx(8, scale), header_h};
  ::DrawTextW(mem_dc, mini_title_.c_str(), -1, &title_rect,
              DT_LEFT | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS |
                  DT_NOPREFIX);
  ::SelectObject(mem_dc, old_font);
  ::DeleteObject(title_font);

  // When no video frame is active, render centered avatar circle + subtitle.
  if (!has_remote_video && !has_local_video) {
    const int body_h = pill_top - header_h;
    const int avatar_d = (std::min)(ScalePx(46, scale), (std::max)(ScalePx(28, scale), body_h - ScalePx(32, scale)));
    const int avatar_x = (width - avatar_d) / 2;
    const int avatar_y = header_h + (std::max)(ScalePx(6, scale), (body_h - avatar_d - ScalePx(22, scale)) / 2);
    RECT avatar_rect{avatar_x, avatar_y, avatar_x + avatar_d, avatar_y + avatar_d};
    FillCircle(mem_dc, avatar_rect, RGB(37, 99, 235), RGB(59, 130, 246), 1);

    HFONT avatar_font = ::CreateFontW(
        -ScalePx(18, scale), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    old_font = ::SelectObject(mem_dc, avatar_font);
    ::SetTextColor(mem_dc, RGB(255, 255, 255));
    const std::wstring initial = FirstDisplayInitial(mini_title_);
    ::DrawTextW(mem_dc, initial.c_str(), -1, &avatar_rect,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
    ::SelectObject(mem_dc, old_font);
    ::DeleteObject(avatar_font);

    HFONT sub_font = ::CreateFontW(
        -ScalePx(12, scale), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE,
        DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS,
        CLEARTYPE_QUALITY, DEFAULT_PITCH | FF_SWISS, L"Segoe UI");
    old_font = ::SelectObject(mem_dc, sub_font);
    ::SetTextColor(mem_dc, RGB(148, 163, 184));
    RECT sub_rect{ScalePx(14, scale), avatar_rect.bottom + ScalePx(4, scale),
                  width - ScalePx(14, scale), pill_top - ScalePx(4, scale)};
    ::DrawTextW(mem_dc, mini_subtitle_.c_str(), -1, &sub_rect,
                DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_END_ELLIPSIS |
                    DT_NOPREFIX);
    ::SelectObject(mem_dc, old_font);
    ::DeleteObject(sub_font);
  }

  // Top-right Pin button.
  const COLORREF pin_bg =
      mini_always_on_top_
          ? (mini_hover_button_ == MiniButtonId::kPin ? RGB(59, 130, 246)
                                                      : RGB(37, 99, 235))
          : (mini_hover_button_ == MiniButtonId::kPin ? RGB(51, 65, 85)
                                                      : RGB(30, 41, 59));
  FillRoundRect(mem_dc, mini_btn_pin_, ScalePx(7, scale), pin_bg,
                RGB(71, 85, 105), 1);
  DrawPinGlyph(mem_dc, mini_btn_pin_, scale, mini_always_on_top_);

  // Top-right Return-to-app button.
  const COLORREF ret_bg = mini_hover_button_ == MiniButtonId::kReturn
                              ? RGB(51, 65, 85)
                              : RGB(30, 41, 59);
  FillRoundRect(mem_dc, mini_btn_return_, ScalePx(7, scale), ret_bg,
                RGB(71, 85, 105), 1);
  DrawReturnGlyph(mem_dc, mini_btn_return_, scale);

  // Bottom control bar pill container.
  RECT pill_rect{mini_btn_mute_.left - ScalePx(14, scale), pill_top,
                 mini_btn_hangup_.right + ScalePx(14, scale),
                 mini_btn_mute_.bottom + ScalePx(7, scale)};
  FillRoundRect(mem_dc, pill_rect, ScalePx(22, scale), RGB(11, 17, 30),
                RGB(39, 52, 73), 1);

  // Mute button.
  const COLORREF mute_bg =
      mini_mic_muted_
          ? (mini_hover_button_ == MiniButtonId::kMute ? RGB(249, 115, 22)
                                                       : RGB(234, 88, 12))
          : (mini_hover_button_ == MiniButtonId::kMute ? RGB(71, 85, 105)
                                                       : RGB(51, 65, 85));
  FillCircle(mem_dc, mini_btn_mute_, mute_bg, mute_bg, 0);
  DrawMicGlyph(mem_dc, mini_btn_mute_, scale, mini_mic_muted_);

  // Camera button.
  const COLORREF cam_bg =
      mini_camera_on_
          ? (mini_hover_button_ == MiniButtonId::kCamera ? RGB(71, 85, 105)
                                                         : RGB(51, 65, 85))
          : (mini_hover_button_ == MiniButtonId::kCamera ? RGB(249, 115, 22)
                                                         : RGB(234, 88, 12));
  FillCircle(mem_dc, mini_btn_camera_, cam_bg, cam_bg, 0);
  DrawCameraGlyph(mem_dc, mini_btn_camera_, scale, mini_camera_on_);

  // Hang Up button (red).
  const COLORREF hang_bg = mini_hover_button_ == MiniButtonId::kHangUp
                               ? RGB(239, 68, 68)
                               : RGB(220, 38, 38);
  FillCircle(mem_dc, mini_btn_hangup_, hang_bg, hang_bg, 0);
  DrawHangUpGlyph(mem_dc, mini_btn_hangup_, scale);

  ::BitBlt(screen_dc, 0, 0, width, height, mem_dc, 0, 0, SRCCOPY);

  ::SelectObject(mem_dc, old_bmp);
  ::DeleteObject(mem_bmp);
  ::DeleteDC(mem_dc);
  ::EndPaint(hwnd, &ps);
}

// static
LRESULT CALLBACK FlutterWindow::MiniWndProc(HWND hwnd, UINT message,
                                            WPARAM wparam,
                                            LPARAM lparam) noexcept {
  if (message == WM_NCCREATE) {
    auto* cs = reinterpret_cast<CREATESTRUCTW*>(lparam);
    ::SetWindowLongPtrW(hwnd, GWLP_USERDATA,
                        reinterpret_cast<LONG_PTR>(cs->lpCreateParams));
    return ::DefWindowProcW(hwnd, message, wparam, lparam);
  }
  auto* self = reinterpret_cast<FlutterWindow*>(
      ::GetWindowLongPtrW(hwnd, GWLP_USERDATA));
  if (self != nullptr) {
    return self->HandleMiniMessage(hwnd, message, wparam, lparam);
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

LRESULT FlutterWindow::HandleMiniMessage(HWND hwnd, UINT message, WPARAM wparam,
                                         LPARAM lparam) noexcept {
  switch (message) {
    case WM_MOUSEACTIVATE:
      // Never steal focus from whichever app the user is working in.
      return MA_NOACTIVATE;

    case WM_ERASEBKGND:
      return 1;

    case WM_PAINT:
      PaintMiniWindow(hwnd);
      return 0;

    case kMiniFrameReadyMessage:
      if (mini_remote_sink_) {
        mini_remote_sink_->ClearPaintPosted();
      }
      if (mini_local_sink_) {
        mini_local_sink_->ClearPaintPosted();
      }
      ::InvalidateRect(hwnd, nullptr, FALSE);
      return 0;

    case WM_DPICHANGED: {
      const auto* suggested = reinterpret_cast<const RECT*>(lparam);
      if (suggested != nullptr) {
        const int w = suggested->right - suggested->left;
        const int h = suggested->bottom - suggested->top;
        ::SetWindowPos(hwnd, nullptr, suggested->left, suggested->top, w, h,
                       SWP_NOZORDER | SWP_NOACTIVATE);
        LayoutMiniButtons(w, h, MiniScaleFactor(hwnd));
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_SETCURSOR:
      if (LOWORD(lparam) == HTCLIENT) {
        POINT pt{};
        ::GetCursorPos(&pt);
        ::ScreenToClient(hwnd, &pt);
        const bool on_btn = HitTestMiniButton(pt.x, pt.y) != MiniButtonId::kNone;
        ::SetCursor(::LoadCursorW(nullptr, on_btn ? IDC_HAND : IDC_ARROW));
        return TRUE;
      }
      break;

    case WM_MOUSEMOVE: {
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      if (mini_dragging_) {
        POINT screen_pt{x, y};
        ::ClientToScreen(hwnd, &screen_pt);
        ::SetWindowPos(hwnd, nullptr, screen_pt.x - mini_drag_offset_.x,
                       screen_pt.y - mini_drag_offset_.y, 0, 0,
                       SWP_NOSIZE | SWP_NOZORDER | SWP_NOACTIVATE);
        return 0;
      }
      if (!mini_tracking_mouse_) {
        TRACKMOUSEEVENT tme{};
        tme.cbSize = sizeof(TRACKMOUSEEVENT);
        tme.dwFlags = TME_LEAVE;
        tme.hwndTrack = hwnd;
        ::TrackMouseEvent(&tme);
        mini_tracking_mouse_ = true;
      }
      const MiniButtonId next_hover = HitTestMiniButton(x, y);
      if (next_hover != mini_hover_button_) {
        mini_hover_button_ = next_hover;
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_MOUSELEAVE:
      mini_tracking_mouse_ = false;
      if (mini_hover_button_ != MiniButtonId::kNone) {
        mini_hover_button_ = MiniButtonId::kNone;
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;

    case WM_LBUTTONDOWN: {
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      const MiniButtonId hit = HitTestMiniButton(x, y);
      if (hit != MiniButtonId::kNone) {
        mini_pressed_button_ = hit;
        ::SetCapture(hwnd);
        ::InvalidateRect(hwnd, nullptr, FALSE);
      } else {
        RECT win_rect{};
        ::GetWindowRect(hwnd, &win_rect);
        POINT screen_pt{x, y};
        ::ClientToScreen(hwnd, &screen_pt);
        mini_drag_offset_.x = screen_pt.x - win_rect.left;
        mini_drag_offset_.y = screen_pt.y - win_rect.top;
        mini_dragging_ = true;
        ::SetCapture(hwnd);
      }
      return 0;
    }

    case WM_LBUTTONUP: {
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      if (mini_dragging_) {
        mini_dragging_ = false;
        ::ReleaseCapture();
        SnapMiniWindowToMonitor();
        return 0;
      }
      if (mini_pressed_button_ != MiniButtonId::kNone) {
        const MiniButtonId pressed = mini_pressed_button_;
        mini_pressed_button_ = MiniButtonId::kNone;
        ::ReleaseCapture();
        if (HitTestMiniButton(x, y) == pressed) {
          HandleMiniButtonClick(pressed);
        }
        ::InvalidateRect(hwnd, nullptr, FALSE);
      }
      return 0;
    }

    case WM_LBUTTONDBLCLK: {
      const int x = GET_X_LPARAM(lparam);
      const int y = GET_Y_LPARAM(lparam);
      if (HitTestMiniButton(x, y) == MiniButtonId::kNone) {
        HandleMiniButtonClick(MiniButtonId::kReturn);
      }
      return 0;
    }

    case WM_CAPTURECHANGED:
      if (mini_dragging_) {
        mini_dragging_ = false;
        SnapMiniWindowToMonitor();
      }
      mini_pressed_button_ = MiniButtonId::kNone;
      return 0;

    case WM_DESTROY:
      if (mini_hwnd_ == hwnd) {
        mini_hwnd_ = nullptr;
      }
      return 0;
  }
  return ::DefWindowProcW(hwnd, message, wparam, lparam);
}

bool FlutterWindow::EnsureTrayIcon() {
  if (tray_icon_added_) {
    return true;
  }
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return false;
  }
  tray_icon_ = {};
  tray_icon_.cbSize = sizeof(NOTIFYICONDATAW);
  tray_icon_.hWnd = hwnd;
  tray_icon_.uID = kTrayIconId;
  tray_icon_.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  tray_icon_.uCallbackMessage = kTrayIconMessage;
  tray_icon_.hIcon = ::LoadIconW(::GetModuleHandleW(nullptr),
                                 MAKEINTRESOURCEW(IDI_APP_ICON));
  ::wcsncpy_s(tray_icon_.szTip, L"Brisk", _TRUNCATE);

  if (::Shell_NotifyIconW(NIM_ADD, &tray_icon_) == FALSE) {
    tray_icon_ = {};
    return false;
  }
  tray_icon_added_ = true;
  return true;
}

void FlutterWindow::RemoveTrayIcon() noexcept {
  if (!tray_icon_added_) {
    return;
  }
  ::Shell_NotifyIconW(NIM_DELETE, &tray_icon_);
  tray_icon_added_ = false;
  tray_icon_ = {};
}

void FlutterWindow::UpdateTrayTooltip() noexcept {
  if (!tray_icon_added_) {
    return;
  }
  std::wstring tip = L"Brisk";
  if (tray_unread_count_ > 0) {
    tip += L" (" + std::to_wstring(tray_unread_count_) + L" unread)";
  }
  tray_icon_.uFlags = NIF_TIP;
  ::wcsncpy_s(tray_icon_.szTip, tip.c_str(), _TRUNCATE);
  ::Shell_NotifyIconW(NIM_MODIFY, &tray_icon_);
}

void FlutterWindow::RestoreFromTray() noexcept {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  if (::IsIconic(hwnd) != FALSE) {
    ::ShowWindow(hwnd, SW_RESTORE);
  } else {
    ::ShowWindow(hwnd, SW_SHOW);
  }
  ::SetForegroundWindow(hwnd);
  ReportWindowFocus(true);
}

void FlutterWindow::ShowTrayContextMenu() noexcept {
  HWND hwnd = GetHandle();
  if (hwnd == nullptr) {
    return;
  }
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) {
    return;
  }
  ::AppendMenuW(menu, MF_STRING, kTrayMenuOpenId, L"Open Brisk");
  ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
  ::AppendMenuW(menu, MF_STRING, kTrayMenuQuitId, L"Quit Brisk");

  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd);
  const UINT cmd = ::TrackPopupMenu(
      menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_NONOTIFY, pt.x, pt.y, 0, hwnd,
      nullptr);
  ::PostMessageW(hwnd, WM_NULL, 0, 0);
  ::DestroyMenu(menu);

  if (cmd == kTrayMenuOpenId) {
    RestoreFromTray();
  } else if (cmd == kTrayMenuQuitId) {
    is_quitting_ = true;
    RemoveTrayIcon();
    ::PostMessageW(hwnd, WM_CLOSE, 0, 0);
  }
}

bool FlutterWindow::SetLaunchAtLogin(bool enabled) noexcept {
  HKEY key = nullptr;
  if (::RegCreateKeyExW(HKEY_CURRENT_USER, kRunRegistryKey, 0, nullptr, 0,
                        KEY_SET_VALUE, nullptr, &key,
                        nullptr) != ERROR_SUCCESS) {
    return false;
  }
  bool ok = false;
  if (enabled) {
    wchar_t exe_path[MAX_PATH] = {};
    const DWORD len = ::GetModuleFileNameW(nullptr, exe_path, MAX_PATH);
    if (len > 0 && len < MAX_PATH) {
      std::wstring value = L"\"";
      value.append(exe_path, len);
      value.append(L"\"");
      const DWORD byte_len =
          static_cast<DWORD>((value.size() + 1) * sizeof(wchar_t));
      ok = ::RegSetValueExW(
               key, kRunRegistryValue, 0, REG_SZ,
               reinterpret_cast<const BYTE*>(value.c_str()), byte_len) ==
           ERROR_SUCCESS;
    }
  } else {
    const LONG rc = ::RegDeleteValueW(key, kRunRegistryValue);
    ok = (rc == ERROR_SUCCESS || rc == ERROR_FILE_NOT_FOUND);
  }
  ::RegCloseKey(key);
  return ok;
}

bool FlutterWindow::GetLaunchAtLogin() const noexcept {
  HKEY key = nullptr;
  if (::RegOpenKeyExW(HKEY_CURRENT_USER, kRunRegistryKey, 0, KEY_QUERY_VALUE,
                      &key) != ERROR_SUCCESS) {
    return false;
  }
  DWORD type = 0;
  DWORD size = 0;
  const LONG rc = ::RegQueryValueExW(key, kRunRegistryValue, nullptr, &type,
                                     nullptr, &size);
  ::RegCloseKey(key);
  return rc == ERROR_SUCCESS && (type == REG_SZ || type == REG_EXPAND_SZ) &&
         size > sizeof(wchar_t);
}

bool FlutterWindow::ShowBalloonNotification(
    const std::wstring& title, const std::wstring& body,
    const std::string& room_id, const std::string& account_user_id) {
  last_notification_room_id_ = room_id;
  last_notification_account_id_ = account_user_id;

  if (!EnsureTrayIcon()) {
    return false;
  }
  tray_icon_.uFlags = NIF_INFO;
  tray_icon_.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND;
  ::wcsncpy_s(tray_icon_.szInfoTitle,
              title.empty() ? L"Brisk" : title.c_str(), _TRUNCATE);
  ::wcsncpy_s(tray_icon_.szInfo,
              body.empty() ? L"New notification" : body.c_str(), _TRUNCATE);
  return ::Shell_NotifyIconW(NIM_MODIFY, &tray_icon_) != FALSE;
}

void FlutterWindow::OnTrayNotification(LPARAM event_code) noexcept {
  if (event_code == WM_RBUTTONUP || event_code == WM_CONTEXTMENU) {
    ShowTrayContextMenu();
    return;
  }
  if (event_code != NIN_BALLOONUSERCLICK && event_code != WM_LBUTTONUP &&
      event_code != WM_LBUTTONDBLCLK) {
    return;
  }

  RestoreFromTray();

  if (event_code == NIN_BALLOONUSERCLICK && native_channel_ != nullptr &&
      (!last_notification_room_id_.empty() ||
       !last_notification_account_id_.empty())) {
    flutter::EncodableMap payload;
    if (!last_notification_room_id_.empty()) {
      payload[flutter::EncodableValue("roomId")] =
          flutter::EncodableValue(last_notification_room_id_);
    }
    if (!last_notification_account_id_.empty()) {
      payload[flutter::EncodableValue("accountUserId")] =
          flutter::EncodableValue(last_notification_account_id_);
    }
    last_notification_room_id_.clear();
    last_notification_account_id_.clear();
    native_channel_->InvokeMethod(
        "openNotification",
        std::make_unique<flutter::EncodableValue>(std::move(payload)));
  }
}

bool FlutterWindow::ComputeWindowFocused() const noexcept {
  HWND hwnd = GetHandle();
  return hwnd != nullptr && ::GetForegroundWindow() == hwnd &&
         ::IsIconic(hwnd) == FALSE;
}

void FlutterWindow::ReportWindowFocus(bool focused) noexcept {
  if (!native_channel_) {
    return;
  }
  if (has_reported_focus_ && last_reported_focus_ == focused) {
    return;
  }
  has_reported_focus_ = true;
  last_reported_focus_ = focused;
  flutter::EncodableMap payload;
  payload[flutter::EncodableValue("focused")] =
      flutter::EncodableValue(focused);
  native_channel_->InvokeMethod(
      "windowFocusChanged",
      std::make_unique<flutter::EncodableValue>(std::move(payload)));
}

LRESULT
FlutterWindow::MessageHandler(HWND hwnd, UINT const message,
                              WPARAM const wparam,
                              LPARAM const lparam) noexcept {
  // Give Flutter, including plugins, an opportunity to handle window messages.
  if (flutter_controller_) {
    std::optional<LRESULT> result =
        flutter_controller_->HandleTopLevelWindowProc(hwnd, message, wparam,
                                                      lparam);
    if (result) {
      return *result;
    }
  }

  switch (message) {
    case WM_CLOSE:
      if (close_to_tray_enabled_ && !is_quitting_) {
        EnsureTrayIcon();
        UpdateTrayTooltip();
        ::ShowWindow(hwnd, SW_HIDE);
        ReportWindowFocus(false);
        return 0;
      }
      break;
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
      }
      break;
    case WM_POWERBROADCAST:
      if (wparam == PBT_APMRESUMEAUTOMATIC || wparam == PBT_APMRESUMESUSPEND) {
        if (native_channel_) {
          native_channel_->InvokeMethod("systemDidWake", nullptr);
        }
      }
      break;
    case WM_ACTIVATE: {
      const LRESULT handled =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      const bool focused =
          LOWORD(wparam) != WA_INACTIVE && ::IsIconic(hwnd) == FALSE;
      ReportWindowFocus(focused);
      return handled;
    }
    case WM_SIZE: {
      const LRESULT handled =
          Win32Window::MessageHandler(hwnd, message, wparam, lparam);
      if (wparam == SIZE_MINIMIZED) {
        ReportWindowFocus(false);
      } else if (wparam == SIZE_RESTORED || wparam == SIZE_MAXIMIZED) {
        ReportWindowFocus(::GetForegroundWindow() == hwnd);
      }
      return handled;
    }
  }

  return Win32Window::MessageHandler(hwnd, message, wparam, lparam);
}
