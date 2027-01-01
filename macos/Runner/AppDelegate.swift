import Cocoa
import FlutterMacOS

@main
class AppDelegate: FlutterAppDelegate {
  static var closeToMenuBarEnabled: Bool = true
  static var isExplicitlyQuitting: Bool = false

  override func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
    return !AppDelegate.closeToMenuBarEnabled
  }

  override func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
    AppDelegate.isExplicitlyQuitting = true
    return .terminateNow
  }

  override func applicationShouldHandleReopen(
    _ sender: NSApplication,
    hasVisibleWindows flag: Bool
  ) -> Bool {
    if !flag {
      for window in sender.windows {
        if window is MainFlutterWindow {
          window.makeKeyAndOrderFront(nil)
          sender.activate(ignoringOtherApps: true)
          break
        }
      }
    }
    return true
  }

  override func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
    return true
  }
}
