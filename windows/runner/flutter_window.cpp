#include "flutter_window.h"

#include <mmsystem.h>
#include <objbase.h>
#include <shlobj.h>
#include <knownfolders.h>

#include <algorithm>
#include <climits>
#include <cstdint>
#include <cwchar>
#include <optional>
#include <string>
#include <utility>
#include <variant>
#include <vector>

#include "flutter/generated_plugin_registrant.h"
#include "resource.h"

namespace {

constexpr const char kNativeChannelName[] = "io.github.mirhajian.brisk/native";
constexpr const char kMiniPanelChannelName[] = "io.github.mirhajian.brisk/mini_panel";
constexpr UINT kTrayIconId = 1;
constexpr const wchar_t kScreenCaptureSettingsUri[] =
    L"ms-settings:privacy-graphicscaptureprogrammatic";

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

  if (method == "clearNotifications") {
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

  if (method == "showMini" || method == "updateMini" || method == "hideMini" ||
      method == "setAlwaysOnTop" || method == "setMiniPinned" ||
      method == "updateMiniFrame" || method == "startScreenShareService" ||
      method == "stopScreenShareService" || method == "detachMiniVideo" ||
      method == "clearMiniFrame" || method == "updateMiniLocalFrame" ||
      method == "clearMiniLocalFrame" || method == "startDrag") {
    result->Success(flutter::EncodableValue(true));
    return;
  }

  if (method == "attachMiniVideo") {
    result->Success(flutter::EncodableValue(false));
    return;
  }

  result->NotImplemented();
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
  if (event_code != NIN_BALLOONUSERCLICK && event_code != WM_LBUTTONUP &&
      event_code != WM_LBUTTONDBLCLK) {
    return;
  }

  HWND hwnd = GetHandle();
  if (hwnd != nullptr) {
    if (::IsIconic(hwnd) != FALSE) {
      ::ShowWindow(hwnd, SW_RESTORE);
    } else {
      ::ShowWindow(hwnd, SW_SHOW);
    }
    ::SetForegroundWindow(hwnd);
  }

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
    case WM_FONTCHANGE:
      if (flutter_controller_ && flutter_controller_->engine()) {
        flutter_controller_->engine()->ReloadSystemFonts();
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
