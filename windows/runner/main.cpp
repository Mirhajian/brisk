#ifndef NOMINMAX
#define NOMINMAX
#endif
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif

#include <windows.h>

#include <flutter/dart_project.h>
#include <flutter/flutter_view_controller.h>
#include <flutter_windows.h>
#include <objbase.h>

#include <cstdlib>
#include <string>
#include <utility>
#include <vector>

#include "flutter_window.h"
#include "utils.h"

int APIENTRY wWinMain(_In_ HINSTANCE instance, _In_opt_ HINSTANCE prev,
                      _In_ wchar_t *command_line, _In_ int show_command) {
  (void)instance;
  (void)prev;
  (void)command_line;
  (void)show_command;
  // Attach to console when present (e.g., 'flutter run') or create a
  // new console when running with a debugger.
  if (!::AttachConsole(ATTACH_PARENT_PROCESS) && ::IsDebuggerPresent()) {
    CreateAndAttachConsole();
  }

  // Initialize COM, so that it is available for use in the library and/or
  // plugins.
  ::CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);

  flutter::DartProject project(L"data");

  std::vector<std::string> command_line_arguments =
      GetCommandLineArguments();

  project.set_dart_entrypoint_arguments(std::move(command_line_arguments));

  FlutterWindow window(project);

  // Match macOS Brisk default window dimensions (1200 x 760), centered on the
  // primary monitor's work area in logical pixels (Win32Window::Create scales
  // origin and size for the monitor DPI).
  constexpr unsigned int kInitialWidth = 1200;
  constexpr unsigned int kInitialHeight = 760;

  unsigned int origin_x = 10;
  unsigned int origin_y = 10;
  unsigned int window_width = kInitialWidth;
  unsigned int window_height = kInitialHeight;

  HMONITOR primary_monitor =
      ::MonitorFromPoint(POINT{0, 0}, MONITOR_DEFAULTTOPRIMARY);
  MONITORINFO monitor_info{};
  monitor_info.cbSize = sizeof(monitor_info);
  const UINT dpi = ::FlutterDesktopGetDpiForMonitor(primary_monitor);
  const double scale_factor =
      dpi > 0 ? static_cast<double>(dpi) / 96.0 : 1.0;

  if (::GetMonitorInfoW(primary_monitor, &monitor_info) != FALSE) {
    const LONG work_left = monitor_info.rcWork.left;
    const LONG work_top = monitor_info.rcWork.top;
    const LONG work_width = monitor_info.rcWork.right - work_left;
    const LONG work_height = monitor_info.rcWork.bottom - work_top;
    const LONG logical_work_w =
        static_cast<LONG>(static_cast<double>(work_width) / scale_factor);
    const LONG logical_work_h =
        static_cast<LONG>(static_cast<double>(work_height) / scale_factor);

    if (logical_work_w > 0 &&
        static_cast<LONG>(window_width) > logical_work_w) {
      window_width = static_cast<unsigned int>(logical_work_w);
    }
    if (logical_work_h > 0 &&
        static_cast<LONG>(window_height) > logical_work_h) {
      window_height = static_cast<unsigned int>(logical_work_h);
    }

    const LONG centered_x =
        static_cast<LONG>(static_cast<double>(work_left) / scale_factor) +
        (logical_work_w - static_cast<LONG>(window_width)) / 2;
    const LONG centered_y =
        static_cast<LONG>(static_cast<double>(work_top) / scale_factor) +
        (logical_work_h - static_cast<LONG>(window_height)) / 2;

    origin_x = centered_x > 0 ? static_cast<unsigned int>(centered_x) : 0u;
    origin_y = centered_y > 0 ? static_cast<unsigned int>(centered_y) : 0u;
  }

  Win32Window::Point origin(origin_x, origin_y);
  Win32Window::Size size(window_width, window_height);
  if (!window.Create(L"Brisk", origin, size)) {
    ::CoUninitialize();
    return EXIT_FAILURE;
  }
  window.SetQuitOnClose(true);

  ::MSG msg;
  while (::GetMessage(&msg, nullptr, 0, 0)) {
    ::TranslateMessage(&msg);
    ::DispatchMessage(&msg);
  }

  ::CoUninitialize();
  return EXIT_SUCCESS;
}
