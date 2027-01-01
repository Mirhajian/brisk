#ifndef RUNNER_FLUTTER_WINDOW_H_
#define RUNNER_FLUTTER_WINDOW_H_

#include "win32_window.h"

#include <flutter/dart_project.h>
#include <flutter/encodable_value.h>
#include <flutter/flutter_view_controller.h>
#include <flutter/method_channel.h>
#include <flutter/standard_method_codec.h>
#include <shellapi.h>

#include <memory>
#include <string>

// A window that hosts the Brisk Flutter view and native Windows platform
// channels.
class FlutterWindow : public Win32Window {
 public:
  // Creates a new FlutterWindow hosting a Flutter view running |project|.
  explicit FlutterWindow(const flutter::DartProject& project);
  virtual ~FlutterWindow();

 protected:
  // Win32Window:
  bool OnCreate() override;
  void OnDestroy() override;
  void OnTrayNotification(LPARAM event_code) noexcept override;
  LRESULT MessageHandler(HWND window, UINT const message, WPARAM const wparam,
                         LPARAM const lparam) noexcept override;

 private:
  enum class MiniButtonId {
    kNone = 0,
    kMute,
    kCamera,
    kHangUp,
    kReturn,
    kPin,
  };

  void RegisterMethodChannels();
  void HandleNativeMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleMiniPanelMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  bool EnsureTrayIcon();
  void RemoveTrayIcon() noexcept;
  void UpdateTrayTooltip() noexcept;
  void ShowTrayContextMenu() noexcept;
  void RestoreFromTray() noexcept;
  bool SetLaunchAtLogin(bool enabled) noexcept;
  bool GetLaunchAtLogin() const noexcept;
  bool ShowBalloonNotification(const std::wstring& title,
                               const std::wstring& body,
                               const std::string& room_id,
                               const std::string& account_user_id);
  bool ComputeWindowFocused() const noexcept;
  void ReportWindowFocus(bool focused) noexcept;
  void SetKeepScreenAwake(bool enabled) noexcept;

  // Native Win32 borderless floating call HUD window.
  bool EnsureMiniWindowClass() noexcept;
  bool EnsureMiniWindow() noexcept;
  void ShowMiniWindow(const flutter::EncodableMap* args);
  void UpdateMiniWindow(const flutter::EncodableMap* args);
  void HideMiniWindow() noexcept;
  void SetMiniAlwaysOnTop(bool enabled) noexcept;
  void DestroyMiniWindow() noexcept;
  void ApplyMiniWindowState(const flutter::EncodableMap* args);
  void ApplyMiniZOrder() noexcept;
  void PositionMiniWindowBottomRight() noexcept;
  void SnapMiniWindowToMonitor() noexcept;
  double MiniScaleFactor(HWND hwnd) const noexcept;
  void LayoutMiniButtons(int width, int height, double scale) noexcept;
  MiniButtonId HitTestMiniButton(int x, int y) const noexcept;
  void HandleMiniButtonClick(MiniButtonId button) noexcept;
  void EmitMiniPanelAction(const char* action) noexcept;
  void PaintMiniWindow(HWND hwnd) noexcept;
  static LRESULT CALLBACK MiniWndProc(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam) noexcept;
  LRESULT HandleMiniMessage(HWND hwnd, UINT message, WPARAM wparam,
                            LPARAM lparam) noexcept;

  // The project to run.
  flutter::DartProject project_;

  // The Flutter instance hosted by this window.
  std::unique_ptr<flutter::FlutterViewController> flutter_controller_;

  // Platform MethodChannels matching macOS/Android Brisk contracts.
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      native_channel_;
  std::unique_ptr<flutter::MethodChannel<flutter::EncodableValue>>
      mini_panel_channel_;

  // System tray notification icon state.
  NOTIFYICONDATAW tray_icon_{};
  bool tray_icon_added_ = false;
  bool close_to_tray_enabled_ = true;
  bool is_quitting_ = false;
  int tray_unread_count_ = 0;
  std::string last_notification_room_id_;
  std::string last_notification_account_id_;

  // Deduplication state for focus change notifications.
  bool has_reported_focus_ = false;
  bool last_reported_focus_ = false;

  // Display wakelock state.
  bool keep_screen_awake_ = false;

  // Floating mini call HUD state.
  class MiniVideoSink;
  void AttachMiniVideoTracks(const flutter::EncodableMap* args);
  void DetachMiniVideoTracks() noexcept;
  HWND mini_hwnd_ = nullptr;
  bool mini_class_registered_ = false;
  bool mini_has_positioned_ = false;
  std::wstring mini_title_ = L"Active Call";
  std::wstring mini_subtitle_ = L"Connecting\u2026";
  bool mini_mic_muted_ = false;
  bool mini_camera_on_ = false;
  bool mini_always_on_top_ = true;
  bool mini_dragging_ = false;
  bool mini_tracking_mouse_ = false;
  POINT mini_drag_offset_{0, 0};
  MiniButtonId mini_hover_button_ = MiniButtonId::kNone;
  MiniButtonId mini_pressed_button_ = MiniButtonId::kNone;
  RECT mini_btn_pin_{};
  RECT mini_btn_return_{};
  RECT mini_btn_mute_{};
  RECT mini_btn_camera_{};
  RECT mini_btn_hangup_{};
  std::unique_ptr<MiniVideoSink> mini_remote_sink_;
  std::unique_ptr<MiniVideoSink> mini_local_sink_;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
