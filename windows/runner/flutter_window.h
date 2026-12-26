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
  void RegisterMethodChannels();
  void HandleNativeMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  void HandleMiniPanelMethodCall(
      const flutter::MethodCall<flutter::EncodableValue>& call,
      std::unique_ptr<flutter::MethodResult<flutter::EncodableValue>> result);
  bool EnsureTrayIcon();
  void RemoveTrayIcon() noexcept;
  bool ShowBalloonNotification(const std::wstring& title,
                               const std::wstring& body,
                               const std::string& room_id,
                               const std::string& account_user_id);
  bool ComputeWindowFocused() const noexcept;
  void ReportWindowFocus(bool focused) noexcept;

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
  std::string last_notification_room_id_;
  std::string last_notification_account_id_;

  // Deduplication state for focus change notifications.
  bool has_reported_focus_ = false;
  bool last_reported_focus_ = false;
};

#endif  // RUNNER_FLUTTER_WINDOW_H_
