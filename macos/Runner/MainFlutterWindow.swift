import AVFoundation
import Cocoa
import CoreAudio
import CoreMedia
import CoreVideo
import FlutterMacOS
import IOKit.pwr_mgt
import Intents
import LocalAuthentication
import ServiceManagement
import UniformTypeIdentifiers
import UserNotifications
import WebRTC
import flutter_webrtc

private final class DraggableOverlayView: NSView {
  override var mouseDownCanMoveWindow: Bool { true }
}

private final class DraggableImageView: NSImageView {
  override var mouseDownCanMoveWindow: Bool { true }
}

/// Zero-copy native macOS video view backed by AVSampleBufferDisplayLayer.
/// - Hardware frames (RTCCVPixelBuffer from FaceTime camera / VideoToolbox H.264)
///   are enqueued directly onto the WindowServer GPU with zero CPU copies.
/// - Software I420 frames (VP8/VP9) are converted into a pooled NV12 buffer with
///   native BT.709 colorimetry attachments (preventing washed-out colors).
/// - hitTest returns nil so dragging anywhere on the video moves the panel.
private final class MiniSampleBufferVideoView: NSView, RTCVideoRenderer {
  private let displayLayer = AVSampleBufferDisplayLayer()
  private let mirrored: Bool
  private let lock = NSLock()
  private var attachedTrack: RTCVideoTrack?
  private var pool: CVPixelBufferPool?
  private var poolWidth: Int32 = 0
  private var poolHeight: Int32 = 0
  private var currentRotation: RTCVideoRotation = ._0
  private var didReportFirstFrame = false
  var onFirstFrame: (() -> Void)?

  override var mouseDownCanMoveWindow: Bool { true }

  override func hitTest(_ point: NSPoint) -> NSView? {
    return nil
  }

  init(mirrored: Bool) {
    self.mirrored = mirrored
    super.init(frame: .zero)
    wantsLayer = true
    layer?.masksToBounds = true
    displayLayer.videoGravity = .resizeAspectFill
    displayLayer.backgroundColor = CGColor.clear
    displayLayer.anchorPoint = CGPoint(x: 0.5, y: 0.5)
    layer?.addSublayer(displayLayer)
  }

  required init?(coder: NSCoder) {
    return nil
  }

  func attach(track: RTCVideoTrack?) {
    lock.lock()
    if attachedTrack === track {
      lock.unlock()
      return
    }
    let prev = attachedTrack
    attachedTrack = track
    didReportFirstFrame = false
    lock.unlock()

    prev?.remove(self)
    if let next = track {
      next.add(self)
    } else {
      DispatchQueue.main.async { [weak self] in
        self?.displayLayer.flushAndRemoveImage()
      }
    }
  }

  func detach() {
    lock.lock()
    let prev = attachedTrack
    attachedTrack = nil
    didReportFirstFrame = false
    pool = nil
    poolWidth = 0
    poolHeight = 0
    lock.unlock()

    prev?.remove(self)
    DispatchQueue.main.async { [weak self] in
      self?.displayLayer.flushAndRemoveImage()
    }
  }

  override func layout() {
    super.layout()
    updateDisplayLayerTransform()
  }

  private func updateDisplayLayerTransform() {
    let b = bounds
    guard b.width > 0, b.height > 0 else { return }
    let rot = currentRotation
    let swapDims = (rot == ._90 || rot == ._270)
    let layerBounds = swapDims
      ? CGRect(x: 0, y: 0, width: b.height, height: b.width)
      : CGRect(x: 0, y: 0, width: b.width, height: b.height)

    var t = CATransform3DIdentity
    if mirrored {
      t = CATransform3DScale(t, -1, 1, 1)
    }
    switch rot {
    case ._90:
      t = CATransform3DRotate(t, -.pi / 2, 0, 0, 1)
    case ._180:
      t = CATransform3DRotate(t, .pi, 0, 0, 1)
    case ._270:
      t = CATransform3DRotate(t, .pi / 2, 0, 0, 1)
    default:
      break
    }

    CATransaction.begin()
    CATransaction.setDisableActions(true)
    displayLayer.bounds = layerBounds
    displayLayer.position = CGPoint(x: b.midX, y: b.midY)
    displayLayer.transform = t
    CATransaction.commit()
  }

  // MARK: - RTCVideoRenderer

  func setSize(_ size: CGSize) {}

  func renderFrame(_ frame: RTCVideoFrame?) {
    guard let frame = frame else { return }
    lock.lock()
    let active = (attachedTrack != nil)
    lock.unlock()
    guard active else { return }

    let pixelBuffer: CVPixelBuffer?
    if let cvBuf = frame.buffer as? RTCCVPixelBuffer {
      pixelBuffer = cvBuf.pixelBuffer
    } else {
      pixelBuffer = makeNV12Buffer(from: frame.buffer.toI420())
    }
    guard let pb = pixelBuffer else { return }

    var formatDesc: CMVideoFormatDescription?
    guard CMVideoFormatDescriptionCreateForImageBuffer(
      allocator: kCFAllocatorDefault,
      imageBuffer: pb,
      formatDescriptionOut: &formatDesc
    ) == noErr, let desc = formatDesc else { return }

    var timing = CMSampleTimingInfo(
      duration: .invalid,
      presentationTimeStamp: .invalid,
      decodeTimeStamp: .invalid
    )
    var sampleBuffer: CMSampleBuffer?
    guard CMSampleBufferCreateReadyWithImageBuffer(
      allocator: kCFAllocatorDefault,
      imageBuffer: pb,
      formatDescription: desc,
      sampleTiming: &timing,
      sampleBufferOut: &sampleBuffer
    ) == noErr, let sb = sampleBuffer else { return }

    if let attachments = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true) {
      let dict = unsafeBitCast(CFArrayGetValueAtIndex(attachments, 0), to: CFMutableDictionary.self)
      CFDictionarySetValue(
        dict,
        Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(),
        Unmanaged.passUnretained(kCFBooleanTrue).toOpaque()
      )
    }

    let rot = frame.rotation
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      if self.displayLayer.status == .failed {
        self.displayLayer.flush()
      }
      if self.currentRotation != rot {
        self.currentRotation = rot
        self.updateDisplayLayerTransform()
      }
      if self.displayLayer.isReadyForMoreMediaData {
        self.displayLayer.enqueue(sb)
      }
      if !self.didReportFirstFrame {
        self.didReportFirstFrame = true
        self.onFirstFrame?()
      }
    }
  }

  private func makeNV12Buffer(from i420: RTCI420BufferProtocol) -> CVPixelBuffer? {
    let w = i420.width
    let h = i420.height
    guard w > 0, h > 0 else { return nil }

    lock.lock()
    if pool == nil || poolWidth != w || poolHeight != h {
      pool = nil
      let attrs: [CFString: Any] = [
        kCVPixelBufferPixelFormatTypeKey: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange,
        kCVPixelBufferWidthKey: Int(w),
        kCVPixelBufferHeightKey: Int(h),
        kCVPixelBufferIOSurfacePropertiesKey: [:],
      ]
      var newPool: CVPixelBufferPool?
      CVPixelBufferPoolCreate(kCFAllocatorDefault, nil, attrs as CFDictionary, &newPool)
      pool = newPool
      poolWidth = w
      poolHeight = h
    }
    let activePool = pool
    lock.unlock()

    guard let p = activePool else { return nil }
    var outPB: CVPixelBuffer?
    guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, p, &outPB) == kCVReturnSuccess,
          let pb = outPB else { return nil }

    // Tag BT.709 colorimetry so WindowServer displays accurate colors.
    CVBufferSetAttachment(pb, kCVImageBufferYCbCrMatrixKey, kCVImageBufferYCbCrMatrix_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(pb, kCVImageBufferColorPrimariesKey, kCVImageBufferColorPrimaries_ITU_R_709_2, .shouldPropagate)
    CVBufferSetAttachment(pb, kCVImageBufferTransferFunctionKey, kCVImageBufferTransferFunction_ITU_R_709_2, .shouldPropagate)

    CVPixelBufferLockBaseAddress(pb, [])
    defer { CVPixelBufferUnlockBaseAddress(pb, []) }

    guard let dstY = CVPixelBufferGetBaseAddressOfPlane(pb, 0)?.assumingMemoryBound(to: UInt8.self),
          let dstUV = CVPixelBufferGetBaseAddressOfPlane(pb, 1)?.assumingMemoryBound(to: UInt8.self)
    else { return nil }
    let dstStrideY = Int32(CVPixelBufferGetBytesPerRowOfPlane(pb, 0))
    let dstStrideUV = Int32(CVPixelBufferGetBytesPerRowOfPlane(pb, 1))

    RTCYUVHelper.i420(
      toNV12: i420.dataY,
      srcStrideY: i420.strideY,
      srcU: i420.dataU,
      srcStrideU: i420.strideU,
      srcV: i420.dataV,
      srcStrideV: i420.strideV,
      dstY: dstY,
      dstStrideY: dstStrideY,
      dstUV: dstUV,
      dstStrideUV: dstStrideUV,
      width: w,
      height: h
    )
    return pb
  }

  deinit {
    attachedTrack?.remove(self)
  }
}

private final class MiniResizeHandle: NSView {
  weak var targetPanel: NSPanel?
  var minSize = NSSize(width: 192, height: 116)
  var maxSize = NSSize(width: 540, height: 340)
  var onResizeEnd: ((NSPanel) -> Void)?

  private var startMouse = NSPoint.zero
  private var startFrame = NSRect.zero

  override var mouseDownCanMoveWindow: Bool { false }

  override func resetCursorRects() {
    super.resetCursorRects()
    addCursorRect(bounds, cursor: .crosshair)
  }

  override func draw(_ dirtyRect: NSRect) {
    super.draw(dirtyRect)
    NSColor(white: 1.0, alpha: 0.45).setStroke()
    let p = NSBezierPath()
    p.lineWidth = 1.4
    p.lineCapStyle = .round
    p.move(to: NSPoint(x: bounds.maxX - 9, y: bounds.minY + 3))
    p.line(to: NSPoint(x: bounds.maxX - 3, y: bounds.minY + 9))
    p.move(to: NSPoint(x: bounds.maxX - 5, y: bounds.minY + 3))
    p.line(to: NSPoint(x: bounds.maxX - 3, y: bounds.minY + 5))
    p.stroke()
  }

  override func mouseDown(with event: NSEvent) {
    guard let panel = targetPanel else { return }
    startMouse = NSEvent.mouseLocation
    startFrame = panel.frame
  }

  override func mouseDragged(with event: NSEvent) {
    guard let panel = targetPanel else { return }
    let current = NSEvent.mouseLocation
    let dx = current.x - startMouse.x
    let dy = current.y - startMouse.y
    let newW = min(max(startFrame.width + dx, minSize.width), maxSize.width)
    let newH = min(max(startFrame.height - dy, minSize.height), maxSize.height)
    let newY = startFrame.maxY - newH
    let next = NSRect(x: startFrame.minX, y: newY, width: newW, height: newH)
    panel.setFrame(next, display: true)
  }

  override func mouseUp(with event: NSEvent) {
    if let panel = targetPanel {
      onResizeEnd?(panel)
    }
  }
}

class MainFlutterWindow: NSWindow, NSWindowDelegate, NSDraggingDestination, NSSoundDelegate, UNUserNotificationCenterDelegate {
  private var miniPanel: NSPanel?
  private var miniChannel: FlutterMethodChannel?
  private var nativeChannel: FlutterMethodChannel?

  private var titleLabel: NSTextField?
  private var subtitleLabel: NSTextField?
  private var remoteMetalView: MiniSampleBufferVideoView?
  private var localVideoContainer: NSView?
  private var localMetalView: MiniSampleBufferVideoView?
  private var muteButton: NSButton?
  private var cameraButton: NSButton?
  private var pinButton: NSButton?

  private var alwaysOnTop = true
  private let frameDefaultsKey = "io.github.mirhajian.brisk.miniPanelFrame.v2"

  private var activeCallSound: NSSound?
  private var activeNotifSounds: [NSSound] = []
  private var didSetupNotifications = false
  private var notificationAuthGranted = false
  private var focusObservers: [NSObjectProtocol] = []
  private var wakeObserver: NSObjectProtocol?
  private var lastReportedFocus: Bool?
  private var displaySleepAssertionID: IOPMAssertionID = 0
  private var hasDisplaySleepAssertion = false
  private var statusItem: NSStatusItem?
  private var statusUnreadMenuItem: NSMenuItem?
  private var trayUnreadCount: Int = 0

  deinit {
    releaseDisplaySleepAssertion()
    removeStatusBarItem()
    for observer in focusObservers {
      NotificationCenter.default.removeObserver(observer)
    }
    if let wake = wakeObserver {
      NSWorkspace.shared.notificationCenter.removeObserver(wake)
      wakeObserver = nil
    }
  }

  override func awakeFromNib() {
    let flutterViewController = FlutterViewController()
    let windowFrame = self.frame
    self.contentViewController = flutterViewController
    self.setFrame(windowFrame, display: true)
    self.title = "Brisk"
    self.minSize = NSSize(width: 520, height: 480)
    self.styleMask.insert(.fullSizeContentView)
    self.titlebarAppearsTransparent = true
    self.titleVisibility = .hidden
    self.titlebarSeparatorStyle = .none
    self.backgroundColor = NSColor(red: 0.09, green: 0.13, blue: 0.17, alpha: 1.0)
    self.isOpaque = true

    let channel = FlutterMethodChannel(
      name: "io.github.mirhajian.brisk/mini_panel",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.miniChannel = channel

    channel.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "showMini":
        self.showMiniPanel(args: args)
        result(true)
      case "updateMini":
        self.updateMiniPanel(args: args)
        result(true)
      case "hideMini":
        self.detachMiniVideoTracks()
        self.miniPanel?.orderOut(nil)
        result(true)
      case "setAlwaysOnTop":
        self.alwaysOnTop = args?["enabled"] as? Bool ?? true
        if let panel = self.miniPanel {
          panel.level = self.alwaysOnTop ? .floating : .normal
          // Keep the standalone panel visible and never pull focus back to main app.
          panel.orderFront(nil)
        }
        self.updatePinButton()
        result(true)
      case "attachMiniVideo":
        self.attachMiniVideoTracks(args: args)
        result(true)
      case "detachMiniVideo":
        self.detachMiniVideoTracks()
        result(true)
      case "updateMiniFrame", "clearMiniFrame", "updateMiniLocalFrame", "clearMiniLocalFrame":
        result(true)
      case "startDrag":
        if let event = NSApp.currentEvent {
          self.performDrag(with: event)
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    let native = FlutterMethodChannel(
      name: "io.github.mirhajian.brisk/native",
      binaryMessenger: flutterViewController.engine.binaryMessenger
    )
    self.nativeChannel = native

    native.setMethodCallHandler { [weak self] call, result in
      guard let self = self else {
        result(nil)
        return
      }
      let args = call.arguments as? [String: Any]
      switch call.method {
      case "playSound":
        let assetName = args?["assetName"] as? String ?? ""
        let loop = args?["loop"] as? Bool ?? false
        result(self.playSound(assetName: assetName, loop: loop))
      case "stopSound":
        self.stopCallSound()
        result(true)
      case "clearNotificationAttachments":
        self.cleanupAllNotificationAttachments()
        result(true)
      case "cancelNotification", "cancelCallNotifications":
        let id = args?["id"] as? String
        self.cancelNotification(id: id)
        result(true)
      case "setKeepScreenAwake":
        let enabled = args?["enabled"] as? Bool ?? false
        result(self.setKeepScreenAwake(enabled: enabled))
      case "setProximityScreenOff":
        result(true)
      case "listNativeAudioDevices":
        result(self.listNativeAudioDevices())
      case "showNotification":
        let id = args?["id"] as? String ?? UUID().uuidString
        let title = args?["title"] as? String ?? "Brisk"
        let subtitle = args?["subtitle"] as? String ?? ""
        let body = args?["body"] as? String ?? ""
        let soundName = args?["soundName"] as? String
        let isCall = args?["isCall"] as? Bool ?? false
        let avatarBytes =
          (args?["avatarBytes"] as? FlutterStandardTypedData)?.data
          ?? (args?["avatarBytes"] as? Data)
        let isLocked = args?["isLocked"] as? Bool ?? false
        let isGroup = args?["isGroup"] as? Bool ?? false
        let senderName = args?["senderName"] as? String
        let roomId = args?["roomId"] as? String
        let accountUserId = args?["accountUserId"] as? String
        self.showNotification(
          id: id,
          title: title,
          subtitle: subtitle,
          body: body,
          soundName: soundName,
          isCall: isCall,
          avatarBytes: avatarBytes,
          isLocked: isLocked,
          isGroup: isGroup,
          senderName: senderName,
          roomId: roomId,
          accountUserId: accountUserId
        )
        result(true)
      case "canEvaluateBiometrics":
        let ctx = LAContext()
        var error: NSError?
        result(ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error))
      case "authenticateBiometrics":
        guard NSApp.isActive && self.computeWindowFocused() else {
          result(false)
          return
        }
        let reason = args?["reason"] as? String ?? "Unlock Brisk"
        let ctx = LAContext()
        var error: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &error) else {
          result(false)
          return
        }
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, localizedReason: reason) { success, _ in
          DispatchQueue.main.async {
            result(success)
          }
        }
      case "isWindowFocused":
        result(self.computeWindowFocused())
      case "readClipboardImage":
        result(self.readClipboardImage())
      case "readClipboardFiles":
        result(self.readClipboardFiles())
      case "setAppIcon":
        let style = args?["style"] as? String ?? "midnight"
        result(self.applyAppIcon(style: style))
      case "setCloseToTray":
        let enabled = args?["enabled"] as? Bool ?? true
        AppDelegate.closeToMenuBarEnabled = enabled
        self.updateStatusBarItemVisibility(visible: enabled)
        result(true)
      case "setTrayUnreadCount":
        let count = args?["count"] as? Int ?? 0
        self.updateTrayUnreadCount(count)
        result(true)
      case "setLaunchAtLogin":
        let enabled = args?["enabled"] as? Bool ?? false
        result(self.setLaunchAtLogin(enabled: enabled))
      case "getLaunchAtLogin":
        result(self.getLaunchAtLogin())
      case "quitApp":
        AppDelegate.isExplicitlyQuitting = true
        self.removeStatusBarItem()
        DispatchQueue.main.async {
          NSApp.terminate(nil)
        }
        result(true)
      default:
        result(FlutterMethodNotImplemented)
      }
    }

    self.delegate = self
    self.registerForDraggedTypes([.fileURL])
    installFocusObservers()
    updateStatusBarItemVisibility(visible: AppDelegate.closeToMenuBarEnabled)
    RegisterGeneratedPlugins(registry: flutterViewController)
    super.awakeFromNib()
  }

  private func computeWindowFocused() -> Bool {
    return NSApp.isActive && self.isKeyWindow && !self.isMiniaturized
  }

  private func reportWindowFocus() {
    let focused = computeWindowFocused()
    if lastReportedFocus == focused { return }
    lastReportedFocus = focused
    nativeChannel?.invokeMethod("windowFocusChanged", arguments: ["focused": focused])
  }

  private func installFocusObservers() {
    let center = NotificationCenter.default
    let windowEvents: [Notification.Name] = [
      NSWindow.didBecomeKeyNotification,
      NSWindow.didResignKeyNotification,
      NSWindow.didMiniaturizeNotification,
      NSWindow.didDeminiaturizeNotification,
    ]
    for name in windowEvents {
      focusObservers.append(
        center.addObserver(forName: name, object: self, queue: .main) { [weak self] _ in
          self?.reportWindowFocus()
        }
      )
    }
    let appEvents: [Notification.Name] = [
      NSApplication.didBecomeActiveNotification,
      NSApplication.didResignActiveNotification,
    ]
    for name in appEvents {
      focusObservers.append(
        center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
          self?.reportWindowFocus()
        }
      )
    }
    focusObservers.append(
      center.addObserver(forName: NSWindow.willCloseNotification, object: self, queue: .main) { [weak self] _ in
        self?.releaseDisplaySleepAssertion()
      }
    )
    wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
      forName: NSWorkspace.didWakeNotification,
      object: nil,
      queue: .main
    ) { [weak self] _ in
      self?.nativeChannel?.invokeMethod("systemDidWake", arguments: nil)
    }
    DispatchQueue.main.async { [weak self] in
      self?.reportWindowFocus()
    }
  }

  func windowShouldClose(_ sender: NSWindow) -> Bool {
    if sender === self && AppDelegate.closeToMenuBarEnabled && !AppDelegate.isExplicitlyQuitting {
      updateStatusBarItemVisibility(visible: true)
      self.orderOut(nil)
      reportWindowFocus()
      return false
    }
    return true
  }

  func windowWillClose(_ notification: Notification) {
    if (notification.object as? NSWindow) === self {
      releaseDisplaySleepAssertion()
      if AppDelegate.isExplicitlyQuitting {
        removeStatusBarItem()
      }
    }
  }

  // MARK: - Menu Bar Tray & Launch at Login

  private func updateStatusBarItemVisibility(visible: Bool) {
    DispatchQueue.main.async { [weak self] in
      guard let self = self else { return }
      if !visible {
        self.removeStatusBarItem()
        return
      }
      if self.statusItem != nil {
        self.refreshStatusBarAppearance()
        return
      }
      let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
      self.statusItem = item
      let menu = NSMenu()

      let openItem = NSMenuItem(
        title: "Open Brisk",
        action: #selector(self.handleStatusOpenBrisk),
        keyEquivalent: ""
      )
      openItem.target = self
      menu.addItem(openItem)

      let unreadItem = NSMenuItem(title: "No unread messages", action: nil, keyEquivalent: "")
      unreadItem.isEnabled = false
      self.statusUnreadMenuItem = unreadItem
      menu.addItem(unreadItem)

      menu.addItem(NSMenuItem.separator())

      let quitItem = NSMenuItem(
        title: "Quit Brisk",
        action: #selector(self.handleStatusQuitBrisk),
        keyEquivalent: "q"
      )
      quitItem.target = self
      menu.addItem(quitItem)

      item.menu = menu
      self.refreshStatusBarAppearance()
    }
  }

  private func removeStatusBarItem() {
    if let item = statusItem {
      NSStatusBar.system.removeStatusItem(item)
      statusItem = nil
      statusUnreadMenuItem = nil
    }
  }

  private func updateTrayUnreadCount(_ count: Int) {
    trayUnreadCount = max(0, count)
    DispatchQueue.main.async { [weak self] in
      self?.refreshStatusBarAppearance()
    }
  }

  private func refreshStatusBarAppearance() {
    guard let item = statusItem, let button = item.button else { return }
    button.image = buildStatusBarTemplateIcon()
    button.imagePosition = trayUnreadCount > 0 ? .imageLeading : .imageOnly
    if trayUnreadCount > 0 {
      let badge = trayUnreadCount > 99 ? "99+" : "\(trayUnreadCount)"
      button.title = " \(badge)"
      button.toolTip = "Brisk (\(trayUnreadCount) unread)"
      statusUnreadMenuItem?.title =
        trayUnreadCount == 1 ? "1 unread message" : "\(trayUnreadCount) unread messages"
    } else {
      button.title = ""
      button.toolTip = "Brisk"
      statusUnreadMenuItem?.title = "No unread messages"
    }
  }

  private func buildStatusBarTemplateIcon() -> NSImage {
    let size = NSSize(width: 18, height: 18)
    let image = NSImage(size: size, flipped: false) { rect in
      NSColor.black.setFill()
      let style = NSMutableParagraphStyle()
      style.alignment = .center
      let attrs: [NSAttributedString.Key: Any] = [
        .font: NSFont.systemFont(ofSize: 13.5, weight: .bold),
        .foregroundColor: NSColor.black,
        .paragraphStyle: style,
      ]
      let glyph = NSAttributedString(string: "B", attributes: attrs)
      let glyphRect = NSRect(x: rect.minX, y: rect.minY + 0.5, width: rect.width, height: rect.height - 1)
      glyph.draw(in: glyphRect)

      let ring = NSBezierPath(roundedRect: rect.insetBy(dx: 1.25, dy: 1.25), xRadius: 4.5, yRadius: 4.5)
      ring.lineWidth = 1.4
      NSColor.black.setStroke()
      ring.stroke()
      return true
    }
    image.isTemplate = true
    return image
  }

  @objc private func handleStatusOpenBrisk() {
    self.makeKeyAndOrderFront(nil)
    if self.isMiniaturized {
      self.deminiaturize(nil)
    }
    NSApp.activate(ignoringOtherApps: true)
    reportWindowFocus()
  }

  @objc private func handleStatusQuitBrisk() {
    AppDelegate.isExplicitlyQuitting = true
    removeStatusBarItem()
    NSApp.terminate(nil)
  }

  private func getLaunchAtLogin() -> [String: Any] {
    if #available(macOS 13.0, *) {
      switch SMAppService.mainApp.status {
      case .enabled:
        return ["enabled": true, "status": "enabled"]
      case .requiresApproval:
        return ["enabled": true, "status": "requiresApproval"]
      case .notRegistered:
        return ["enabled": false, "status": "notRegistered"]
      case .notFound:
        return ["enabled": false, "status": "notFound"]
      @unknown default:
        return ["enabled": false, "status": "unknown"]
      }
    }
    return ["enabled": false, "status": "unsupported"]
  }

  private func setLaunchAtLogin(enabled: Bool) -> [String: Any] {
    if #available(macOS 13.0, *) {
      do {
        if enabled {
          try SMAppService.mainApp.register()
        } else {
          try SMAppService.mainApp.unregister()
        }
        return getLaunchAtLogin()
      } catch {
        var result = getLaunchAtLogin()
        result["error"] = error.localizedDescription
        return result
      }
    }
    return ["enabled": false, "status": "unsupported"]
  }

  // MARK: - Display Wakelock (IOKit)

  private func setKeepScreenAwake(enabled: Bool) -> Bool {
    if !enabled {
      releaseDisplaySleepAssertion()
      return true
    }
    if hasDisplaySleepAssertion {
      return true
    }
    var assertionID: IOPMAssertionID = 0
    let status = IOPMAssertionCreateWithName(
      kIOPMAssertionTypePreventUserIdleDisplaySleep as CFString,
      IOPMAssertionLevel(kIOPMAssertionLevelOn),
      "Brisk active video call or screen share" as CFString,
      &assertionID
    )
    if status == kIOReturnSuccess {
      displaySleepAssertionID = assertionID
      hasDisplaySleepAssertion = true
      return true
    }
    return false
  }

  private func releaseDisplaySleepAssertion() {
    guard hasDisplaySleepAssertion else { return }
    IOPMAssertionRelease(displaySleepAssertionID)
    displaySleepAssertionID = 0
    hasDisplaySleepAssertion = false
  }

  // MARK: - CoreAudio Device Enumeration

  private func defaultCoreAudioDevice(selector: AudioObjectPropertySelector) -> AudioDeviceID {
    var address = AudioObjectPropertyAddress(
      mSelector: selector,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: AudioObjectPropertyElement(0)
    )
    var deviceID: AudioDeviceID = 0
    var size = UInt32(MemoryLayout<AudioDeviceID>.size)
    let status = AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      0,
      nil,
      &size,
      &deviceID
    )
    return status == noErr ? deviceID : 0
  }

  private func coreAudioStringProperty(
    deviceID: AudioDeviceID,
    selector: AudioObjectPropertySelector
  ) -> String? {
    var address = AudioObjectPropertyAddress(
      mSelector: selector,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: AudioObjectPropertyElement(0)
    )
    var cfString: Unmanaged<CFString>?
    var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
    let status = AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &cfString)
    guard status == noErr, let value = cfString?.takeRetainedValue() else {
      return nil
    }
    return value as String
  }

  private func coreAudioChannelCount(
    deviceID: AudioDeviceID,
    scope: AudioObjectPropertyScope
  ) -> Int {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyStreamConfiguration,
      mScope: scope,
      mElement: AudioObjectPropertyElement(0)
    )
    var dataSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(deviceID, &address, 0, nil, &dataSize) == noErr,
          dataSize > 0
    else {
      return 0
    }
    let rawBuffer = UnsafeMutableRawPointer.allocate(
      byteCount: Int(dataSize),
      alignment: MemoryLayout<AudioBufferList>.alignment
    )
    defer { rawBuffer.deallocate() }
    guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &dataSize, rawBuffer) == noErr else {
      return 0
    }
    let bufferListPtr = rawBuffer.assumingMemoryBound(to: AudioBufferList.self)
    let buffers = UnsafeMutableAudioBufferListPointer(bufferListPtr)
    var totalChannels = 0
    for buffer in buffers {
      totalChannels += Int(buffer.mNumberChannels)
    }
    return totalChannels
  }

  private func coreAudioTransportType(deviceID: AudioDeviceID) -> String {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioDevicePropertyTransportType,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: AudioObjectPropertyElement(0)
    )
    var transport: UInt32 = 0
    var size = UInt32(MemoryLayout<UInt32>.size)
    guard AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &transport) == noErr else {
      return "unknown"
    }
    switch transport {
    case kAudioDeviceTransportTypeBuiltIn:
      return "builtin"
    case kAudioDeviceTransportTypeUSB:
      return "usb"
    case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE:
      return "bluetooth"
    case kAudioDeviceTransportTypeVirtual:
      return "virtual"
    case kAudioDeviceTransportTypeAggregate, kAudioDeviceTransportTypeAutoAggregate:
      return "aggregate"
    case kAudioDeviceTransportTypeAirPlay:
      return "airplay"
    case kAudioDeviceTransportTypeHDMI:
      return "hdmi"
    case kAudioDeviceTransportTypeDisplayPort:
      return "displayport"
    case kAudioDeviceTransportTypeThunderbolt:
      return "thunderbolt"
    case kAudioDeviceTransportTypePCI:
      return "pci"
    default:
      return "unknown"
    }
  }

  private func listNativeAudioDevices() -> [[String: Any]] {
    var address = AudioObjectPropertyAddress(
      mSelector: kAudioHardwarePropertyDevices,
      mScope: kAudioObjectPropertyScopeGlobal,
      mElement: AudioObjectPropertyElement(0)
    )
    var dataSize: UInt32 = 0
    guard AudioObjectGetPropertyDataSize(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      0,
      nil,
      &dataSize
    ) == noErr, dataSize > 0 else {
      return []
    }

    let deviceCount = Int(dataSize) / MemoryLayout<AudioDeviceID>.size
    var deviceIDs = [AudioDeviceID](repeating: 0, count: deviceCount)
    guard AudioObjectGetPropertyData(
      AudioObjectID(kAudioObjectSystemObject),
      &address,
      0,
      nil,
      &dataSize,
      &deviceIDs
    ) == noErr else {
      return []
    }

    let defaultInputID = defaultCoreAudioDevice(selector: kAudioHardwarePropertyDefaultInputDevice)
    let defaultOutputID = defaultCoreAudioDevice(selector: kAudioHardwarePropertyDefaultOutputDevice)

    var results: [[String: Any]] = []
    results.reserveCapacity(deviceIDs.count)
    for deviceID in deviceIDs {
      let uid = coreAudioStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceUID) ?? ""
      let name = coreAudioStringProperty(deviceID: deviceID, selector: kAudioDevicePropertyDeviceNameCFString) ?? ""
      if uid.isEmpty && name.isEmpty { continue }
      let isInput = coreAudioChannelCount(deviceID: deviceID, scope: kAudioDevicePropertyScopeInput) > 0
      let isOutput = coreAudioChannelCount(deviceID: deviceID, scope: kAudioDevicePropertyScopeOutput) > 0
      if !isInput && !isOutput { continue }
      let transport = coreAudioTransportType(deviceID: deviceID)
      results.append([
        "deviceId": uid,
        "name": name,
        "transportType": transport,
        "isInput": isInput,
        "isOutput": isOutput,
        "isDefaultInput": isInput && deviceID == defaultInputID,
        "isDefaultOutput": isOutput && deviceID == defaultOutputID,
      ])
    }
    return results
  }

  // MARK: - Notification Cancellation

  private func cancelNotification(id: String?) {
    let center = UNUserNotificationCenter.current()
    if let targetId = id?.trimmingCharacters(in: .whitespacesAndNewlines), !targetId.isEmpty {
      center.removeDeliveredNotifications(withIdentifiers: [targetId])
      center.removePendingNotificationRequests(withIdentifiers: [targetId])
      return
    }
    center.getDeliveredNotifications { notifications in
      let callIds = notifications
        .filter { $0.request.content.categoryIdentifier == "BRISK_CALL" }
        .map { $0.request.identifier }
      if !callIds.isEmpty {
        center.removeDeliveredNotifications(withIdentifiers: callIds)
      }
    }
    center.getPendingNotificationRequests { requests in
      let callIds = requests
        .filter { $0.content.categoryIdentifier == "BRISK_CALL" }
        .map { $0.identifier }
      if !callIds.isEmpty {
        center.removePendingNotificationRequests(withIdentifiers: callIds)
      }
    }
  }

  // MARK: - Clipboard Image & File Paste

  private static let imageExtensions: Set<String> = [
    "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff",
  ]
  private static let videoExtensions: Set<String> = [
    "mp4", "mov", "m4v", "mkv", "webm", "avi",
  ]

  private func isImageFile(url: URL) -> Bool {
    let ext = url.pathExtension.lowercased()
    if Self.imageExtensions.contains(ext) { return true }
    if let type = UTType(filenameExtension: ext) {
      return type.conforms(to: .image)
    }
    return false
  }

  private func isMediaFile(url: URL) -> Bool {
    if isImageFile(url: url) { return true }
    let ext = url.pathExtension.lowercased()
    if Self.videoExtensions.contains(ext) { return true }
    if let type = UTType(filenameExtension: ext) {
      return type.conforms(to: .movie) || type.conforms(to: .video)
    }
    return false
  }

  private func imageDimensions(for data: Data, fallback: NSImage? = nil) -> (Int, Int) {
    if let rep = NSBitmapImageRep(data: data), rep.pixelsWide > 0, rep.pixelsHigh > 0 {
      return (rep.pixelsWide, rep.pixelsHigh)
    }
    if let img = fallback ?? NSImage(data: data) {
      if let rep = img.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
        return (rep.pixelsWide, rep.pixelsHigh)
      }
      return (max(Int(img.size.width.rounded()), 1), max(Int(img.size.height.rounded()), 1))
    }
    return (0, 0)
  }

  private func pngData(from image: NSImage) -> (Data, Int, Int)? {
    if let rep = image.representations.compactMap({ $0 as? NSBitmapImageRep }).first,
      let data = rep.representation(using: .png, properties: [:])
    {
      let w = rep.pixelsWide > 0 ? rep.pixelsWide : Int(image.size.width.rounded())
      let h = rep.pixelsHigh > 0 ? rep.pixelsHigh : Int(image.size.height.rounded())
      return (data, w, h)
    }
    guard let tiff = image.tiffRepresentation,
      let rep = NSBitmapImageRep(data: tiff),
      let data = rep.representation(using: .png, properties: [:])
    else {
      return nil
    }
    let w = rep.pixelsWide > 0 ? rep.pixelsWide : Int(image.size.width.rounded())
    let h = rep.pixelsHigh > 0 ? rep.pixelsHigh : Int(image.size.height.rounded())
    return (data, w, h)
  }

  private func writeTempClipboardPng(data: Data, width: Int, height: Int) -> [String: Any]? {
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("brisk_paste_\(UUID().uuidString).png")
    do {
      try data.write(to: url, options: .atomic)
    } catch {
      return nil
    }
    let ts = Int(Date().timeIntervalSince1970 * 1000)
    return [
      "path": url.path,
      "filename": "clipboard_\(ts).png",
      "mimeType": "image/png",
      "width": width,
      "height": height,
    ]
  }

  private func readClipboardFileURLs(from pb: NSPasteboard) -> [URL] {
    let options: [NSPasteboard.ReadingOptionKey: Any] = [.urlReadingFileURLsOnly: true]
    guard let urls = pb.readObjects(forClasses: [NSURL.self], options: options) as? [URL] else {
      return []
    }
    let fm = FileManager.default
    return urls.filter { url in
      guard url.isFileURL else { return false }
      var isDir: ObjCBool = false
      return fm.fileExists(atPath: url.path, isDirectory: &isDir) && !isDir.boolValue
    }
  }

  private func readClipboardFiles() -> [String]? {
    let paths = readClipboardFileURLs(from: NSPasteboard.general).map { $0.path }
    return paths.isEmpty ? nil : paths
  }

  private func readClipboardImage() -> [String: Any]? {
    let pb = NSPasteboard.general

    // Prefer copied image file URLs over Finder thumbnail icon representations.
    let fileURLs = readClipboardFileURLs(from: pb)
    if let firstURL = fileURLs.first, isImageFile(url: firstURL) {
      if firstURL.pathExtension.lowercased() == "png",
        let data = try? Data(contentsOf: firstURL)
      {
        let (w, h) = imageDimensions(for: data)
        if let result = writeTempClipboardPng(data: data, width: w, height: h) {
          return result
        }
      }
      if let img = NSImage(contentsOf: firstURL),
        let (data, w, h) = pngData(from: img)
      {
        if let result = writeTempClipboardPng(data: data, width: w, height: h) {
          return result
        }
      }
    }

    if let png = pb.data(forType: .png), !png.isEmpty {
      let (w, h) = imageDimensions(for: png)
      if let result = writeTempClipboardPng(data: png, width: w, height: h) {
        return result
      }
    }

    if let tiff = pb.data(forType: .tiff),
      let rep = NSBitmapImageRep(data: tiff),
      let png = rep.representation(using: .png, properties: [:])
    {
      return writeTempClipboardPng(data: png, width: rep.pixelsWide, height: rep.pixelsHigh)
    }

    if let images = pb.readObjects(forClasses: [NSImage.self], options: nil) as? [NSImage],
      let img = images.first,
      let (data, w, h) = pngData(from: img)
    {
      return writeTempClipboardPng(data: data, width: w, height: h)
    }

    return nil
  }

  // MARK: - Window File Drag & Drop

  private func dragFileURLs(from sender: NSDraggingInfo) -> [URL] {
    return readClipboardFileURLs(from: sender.draggingPasteboard)
  }

  private func normalizedDropYFraction(for sender: NSDraggingInfo) -> Double {
    let height = max(self.frame.height, 1.0)
    let yFromTop = 1.0 - (sender.draggingLocation.y / height)
    return Double(min(max(yFromTop, 0.0), 1.0))
  }

  func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
    let urls = dragFileURLs(from: sender)
    guard !urls.isEmpty else { return [] }
    let hasMedia = urls.contains { isMediaFile(url: $0) }
    nativeChannel?.invokeMethod(
      "dragEntered",
      arguments: [
        "count": urls.count,
        "hasMedia": hasMedia,
        "dropYFraction": normalizedDropYFraction(for: sender),
      ]
    )
    return .copy
  }

  func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
    let urls = dragFileURLs(from: sender)
    guard !urls.isEmpty else { return [] }
    let hasMedia = urls.contains { isMediaFile(url: $0) }
    nativeChannel?.invokeMethod(
      "dragUpdated",
      arguments: [
        "count": urls.count,
        "hasMedia": hasMedia,
        "dropYFraction": normalizedDropYFraction(for: sender),
      ]
    )
    return .copy
  }

  func draggingExited(_ sender: NSDraggingInfo?) {
    nativeChannel?.invokeMethod("dragExited", arguments: nil)
  }

  func draggingEnded(_ sender: NSDraggingInfo) {
    nativeChannel?.invokeMethod("dragExited", arguments: nil)
  }

  func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
    let urls = dragFileURLs(from: sender)
    nativeChannel?.invokeMethod("dragExited", arguments: nil)
    guard !urls.isEmpty else { return false }
    let paths = urls.map { $0.path }
    nativeChannel?.invokeMethod(
      "filesDropped",
      arguments: [
        "paths": paths,
        "dropYFraction": normalizedDropYFraction(for: sender),
      ]
    )
    return true
  }

  // MARK: - Runtime App Icon Switching

  private func applyAppIcon(style: String) -> Bool {
    let legacyMap: [String: String] = [
      "glass_light": "daylight",
      "glass_dark": "midnight",
      "azure": "cobalt",
      "clear": "daylight",
      "obsidian": "slate",
      "aurora": "ocean",
    ]
    let allowed: Set<String> = [
      "midnight", "daylight", "cobalt", "slate", "ocean", "mono",
    ]
    let mapped = legacyMap[style] ?? style
    let clean = allowed.contains(mapped) ? mapped : "daylight"
    var candidatePaths: [String] = []
    if let frameworksURL = Bundle.main.privateFrameworksURL {
      candidatePaths.append(
        frameworksURL
          .appendingPathComponent("App.framework/Resources/flutter_assets/assets/icons/brisk_\(clean).png")
          .path
      )
    }
    if let resPath = Bundle.main.path(
      forResource: "brisk_\(clean)",
      ofType: "png",
      inDirectory: "flutter_assets/assets/icons"
    ) {
      candidatePaths.append(resPath)
    }
    for path in candidatePaths {
      if FileManager.default.fileExists(atPath: path), let img = NSImage(contentsOfFile: path) {
        DispatchQueue.main.async {
          NSApp.applicationIconImage = img
        }
        return true
      }
    }
    return false
  }

  // MARK: - Native Audio

  private func resolveSoundPath(assetName: String) -> String? {
    let trimmed = assetName.trimmingCharacters(in: .whitespacesAndNewlines)
    let clean = trimmed.hasSuffix(".wav") ? String(trimmed.dropLast(4)) : trimmed
    guard !clean.isEmpty, !clean.contains("/"), !clean.contains("..") else {
      return nil
    }
    if let frameworksURL = Bundle.main.privateFrameworksURL {
      let flutterAssetPath = frameworksURL
        .appendingPathComponent("App.framework/Resources/flutter_assets/assets/sounds/\(clean).wav")
        .path
      if FileManager.default.fileExists(atPath: flutterAssetPath) {
        return flutterAssetPath
      }
    }
    if let path = Bundle.main.path(
      forResource: clean,
      ofType: "wav",
      inDirectory: "flutter_assets/assets/sounds"
    ) {
      return path
    }
    return Bundle.main.path(
      forResource: clean,
      ofType: "wav",
      inDirectory: "assets/sounds"
    )
  }

  private func playSound(assetName: String, loop: Bool) -> Bool {
    guard let path = resolveSoundPath(assetName: assetName),
      let sound = NSSound(contentsOfFile: path, byReference: true)
    else {
      return false
    }

    if loop {
      stopCallSound()
      sound.loops = true
      activeCallSound = sound
      return sound.play()
    }

    sound.loops = false
    sound.delegate = self
    activeNotifSounds.append(sound)
    let started = sound.play()
    if !started {
      activeNotifSounds.removeAll { $0 === sound }
    }
    return started
  }

  private func stopCallSound() {
    activeCallSound?.stop()
    activeCallSound = nil
  }

  func sound(_ sound: NSSound, didFinishPlaying flag: Bool) {
    activeNotifSounds.removeAll { $0 === sound }
  }

  // MARK: - Native Notifications

  private func ensureNotificationsConfigured(completion: @escaping () -> Void) {
    let center = UNUserNotificationCenter.current()
    if didSetupNotifications {
      completion()
      return
    }
    didSetupNotifications = true
    center.delegate = self

    let callCategory = UNNotificationCategory(
      identifier: "BRISK_CALL",
      actions: [],
      intentIdentifiers: [],
      options: []
    )
    let msgIntentIds: [String]
    if #available(macOS 12.0, *) {
      msgIntentIds = ["INSendMessageIntent"]
    } else {
      msgIntentIds = []
    }
    let msgCategory = UNNotificationCategory(
      identifier: "BRISK_MSG",
      actions: [],
      intentIdentifiers: msgIntentIds,
      options: []
    )
    center.setNotificationCategories([callCategory, msgCategory])

    center.requestAuthorization(options: [.alert, .sound, .badge]) { [weak self] granted, _ in
      DispatchQueue.main.async {
        self?.notificationAuthGranted = granted
        completion()
      }
    }
  }

  private func loadBriskLogoImage() -> NSImage? {
    if let icnsURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
      let icnsImage = NSImage(contentsOf: icnsURL),
      icnsImage.size.width > 0, icnsImage.size.height > 0
    {
      return icnsImage
    }
    if let appIcon = NSApp.applicationIconImage,
      appIcon.size.width > 0, appIcon.size.height > 0
    {
      return appIcon
    }
    var candidatePaths: [String] = []
    if let frameworksURL = Bundle.main.privateFrameworksURL {
      candidatePaths.append(
        frameworksURL
          .appendingPathComponent("App.framework/Resources/flutter_assets/assets/logo/brisk_logo.png")
          .path
      )
      candidatePaths.append(
        frameworksURL
          .appendingPathComponent("App.framework/Resources/flutter_assets/assets/icons/brisk_daylight.png")
          .path
      )
    }
    if let resPath = Bundle.main.path(
      forResource: "brisk_logo",
      ofType: "png",
      inDirectory: "flutter_assets/assets/logo"
    ) {
      candidatePaths.append(resPath)
    }
    if let resPath = Bundle.main.path(
      forResource: "brisk_logo",
      ofType: "png",
      inDirectory: "assets/logo"
    ) {
      candidatePaths.append(resPath)
    }
    for path in candidatePaths {
      if FileManager.default.fileExists(atPath: path), let img = NSImage(contentsOfFile: path) {
        return img
      }
    }
    return nil
  }

  private func renderNotificationPng(
    from image: NSImage,
    size: Int = 256,
    circular: Bool,
    cornerRadiusRatio: CGFloat = 0.2237
  ) -> Data? {
    guard size > 0 else { return nil }
    guard let rep = NSBitmapImageRep(
      bitmapDataPlanes: nil,
      pixelsWide: size,
      pixelsHigh: size,
      bitsPerSample: 8,
      samplesPerPixel: 4,
      hasAlpha: true,
      isPlanar: false,
      colorSpaceName: .deviceRGB,
      bytesPerRow: 0,
      bitsPerPixel: 0
    ) else {
      return nil
    }
    rep.size = NSSize(width: size, height: size)

    guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else {
      return nil
    }
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = ctx
    ctx.imageInterpolation = .high

    let canvasRect = NSRect(x: 0, y: 0, width: size, height: size)
    NSColor.clear.setFill()
    canvasRect.fill()

    let clipPath: NSBezierPath
    if circular {
      clipPath = NSBezierPath(ovalIn: canvasRect)
    } else {
      let radius = CGFloat(size) * cornerRadiusRatio
      clipPath = NSBezierPath(roundedRect: canvasRect, xRadius: radius, yRadius: radius)
    }
    clipPath.addClip()

    var srcSize = image.size
    if let bestRep = image.representations
      .sorted(by: { ($0.pixelsWide * $0.pixelsHigh) > ($1.pixelsWide * $1.pixelsHigh) })
      .first,
      bestRep.pixelsWide > 0, bestRep.pixelsHigh > 0
    {
      srcSize = NSSize(width: bestRep.pixelsWide, height: bestRep.pixelsHigh)
    }
    let targetRect: NSRect
    if srcSize.width > 0 && srcSize.height > 0 {
      let scale = max(CGFloat(size) / srcSize.width, CGFloat(size) / srcSize.height)
      let drawW = srcSize.width * scale
      let drawH = srcSize.height * scale
      targetRect = NSRect(
        x: (CGFloat(size) - drawW) / 2.0,
        y: (CGFloat(size) - drawH) / 2.0,
        width: drawW,
        height: drawH
      )
    } else {
      targetRect = canvasRect
    }

    image.draw(
      in: targetRect,
      from: .zero,
      operation: .sourceOver,
      fraction: 1.0,
      respectFlipped: false,
      hints: [.interpolation: NSImageInterpolation.high]
    )

    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])
  }

  private func writeNotificationAttachment(pngData: Data, identifier: String) -> UNNotificationAttachment? {
    let url = URL(fileURLWithPath: NSTemporaryDirectory())
      .appendingPathComponent("brisk_notif_\(UUID().uuidString).png")
    do {
      try pngData.write(to: url, options: .atomic)
      let options: [AnyHashable: Any] = [
        UNNotificationAttachmentOptionsThumbnailHiddenKey: false,
      ]
      return try UNNotificationAttachment(identifier: identifier, url: url, options: options)
    } catch {
      try? FileManager.default.removeItem(at: url)
      return nil
    }
  }

  private func cleanupStaleNotificationAttachments() {
    let fm = FileManager.default
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
    guard let entries = try? fm.contentsOfDirectory(
      at: tmpDir,
      includingPropertiesForKeys: [.contentModificationDateKey],
      options: [.skipsHiddenFiles]
    ) else {
      return
    }
    let cutoff = Date().addingTimeInterval(-3600)
    for url in entries where url.lastPathComponent.hasPrefix("brisk_notif_") && url.pathExtension == "png" {
      if let values = try? url.resourceValues(forKeys: [.contentModificationDateKey]),
        let modified = values.contentModificationDate,
        modified < cutoff
      {
        try? fm.removeItem(at: url)
      }
    }
  }

  private func cleanupAllNotificationAttachments() {
    let fm = FileManager.default
    let tmpDir = URL(fileURLWithPath: NSTemporaryDirectory())
    guard let entries = try? fm.contentsOfDirectory(
      at: tmpDir,
      includingPropertiesForKeys: nil,
      options: [.skipsHiddenFiles]
    ) else {
      return
    }
    for url in entries where url.lastPathComponent.hasPrefix("brisk_notif_") && url.pathExtension == "png" {
      try? fm.removeItem(at: url)
    }
  }

  private func showNotification(
    id: String,
    title: String,
    subtitle: String,
    body: String,
    soundName: String?,
    isCall: Bool,
    avatarBytes: Data?,
    isLocked: Bool,
    isGroup: Bool,
    senderName: String?,
    roomId: String?,
    accountUserId: String?
  ) {
    ensureNotificationsConfigured { [weak self] in
      guard let self = self else { return }
      self.cleanupStaleNotificationAttachments()

      let content = UNMutableNotificationContent()
      content.title = title
      if !subtitle.isEmpty {
        content.subtitle = subtitle
      }
      let trimmedSender = senderName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if !isLocked && isGroup && !trimmedSender.isEmpty
        && !body.hasPrefix("\(trimmedSender):")
        && !body.hasPrefix("\(trimmedSender) ")
      {
        content.body = "\(trimmedSender): \(body)"
      } else {
        content.body = body
      }
      content.categoryIdentifier = isCall ? "BRISK_CALL" : "BRISK_MSG"

      var userInfo: [AnyHashable: Any] = [:]
      if let accountUserId = accountUserId, !accountUserId.isEmpty {
        userInfo["accountUserId"] = accountUserId
      }
      if let roomId = roomId, !roomId.isEmpty {
        userInfo["roomId"] = roomId
      }
      if !userInfo.isEmpty {
        content.userInfo = userInfo
      }

      // Suppress OS default sound for silent or custom Brisk-synthesized chimes
      // so SoundService can play the chosen tone without overlapping pings.
      let normalizedSound = soundName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
      if normalizedSound == "default" {
        content.sound = .default
      } else {
        content.sound = nil
      }

      var circularAvatarData: Data?
      if isLocked {
        // Never leak sender avatar while the app is locked; attach rounded Brisk icon.
        if let logo = self.loadBriskLogoImage(),
          let logoPng = self.renderNotificationPng(from: logo, size: 256, circular: false),
          let attachment = self.writeNotificationAttachment(pngData: logoPng, identifier: "brisk-icon")
        {
          content.attachments = [attachment]
        }
      } else if let avatarBytes = avatarBytes, !avatarBytes.isEmpty,
        let avatarImage = NSImage(data: avatarBytes),
        let avatarPng = self.renderNotificationPng(from: avatarImage, size: 256, circular: true)
      {
        circularAvatarData = avatarPng
        if let attachment = self.writeNotificationAttachment(pngData: avatarPng, identifier: "brisk-avatar") {
          content.attachments = [attachment]
        }
      } else if let logo = self.loadBriskLogoImage(),
        let logoPng = self.renderNotificationPng(from: logo, size: 256, circular: false),
        let attachment = self.writeNotificationAttachment(pngData: logoPng, identifier: "brisk-icon")
      {
        content.attachments = [attachment]
      }

      var finalContent: UNNotificationContent = content
      if #available(macOS 12.0, *), !isLocked, let circularData = circularAvatarData {
        let displaySender = trimmedSender.isEmpty ? title : trimmedSender
        let conversationId: String
        if let rid = roomId, !rid.isEmpty {
          conversationId = rid
        } else if !id.isEmpty {
          conversationId = id
        } else {
          conversationId = UUID().uuidString
        }
        let handleValue = "\(conversationId):\(displaySender)"
        let handle = INPersonHandle(value: handleValue, type: .unknown)
        let intentImage = INImage(imageData: circularData)
        let person = INPerson(
          personHandle: handle,
          nameComponents: nil,
          displayName: displaySender,
          image: intentImage,
          contactIdentifier: nil,
          customIdentifier: handleValue
        )
        let intent = INSendMessageIntent(
          recipients: isGroup ? [person] : nil,
          outgoingMessageType: .outgoingMessageText,
          content: content.body,
          speakableGroupName: isGroup ? INSpeakableString(spokenPhrase: title) : nil,
          conversationIdentifier: conversationId,
          serviceName: "Brisk",
          sender: person,
          attachments: nil
        )
        do {
          finalContent = try content.updating(from: intent)
        } catch {
          finalContent = content
        }
      }

      let request = UNNotificationRequest(
        identifier: id.isEmpty ? UUID().uuidString : id,
        content: finalContent,
        trigger: nil
      )
      UNUserNotificationCenter.current().add(request, withCompletionHandler: nil)
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    willPresent notification: UNNotification,
    withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
  ) {
    if #available(macOS 11.0, *) {
      completionHandler([.banner, .list])
    } else {
      completionHandler([.alert])
    }
  }

  func userNotificationCenter(
    _ center: UNUserNotificationCenter,
    didReceive response: UNNotificationResponse,
    withCompletionHandler completionHandler: @escaping () -> Void
  ) {
    NSApp.activate(ignoringOtherApps: true)
    self.makeKeyAndOrderFront(nil)
    let userInfo = response.notification.request.content.userInfo
    var payload: [String: Any] = [:]
    if let accountUserId = userInfo["accountUserId"] as? String, !accountUserId.isEmpty {
      payload["accountUserId"] = accountUserId
    }
    if let roomId = userInfo["roomId"] as? String, !roomId.isEmpty {
      payload["roomId"] = roomId
    }
    if !payload.isEmpty {
      nativeChannel?.invokeMethod("openNotification", arguments: payload)
    }
    completionHandler()
  }

  // Decode and downscale off the main thread and drop stale frames under load.
  // Zero-copy Metal rendering: look up live RTCVideoTrack directly from
  // FlutterWebRTCPlugin and bind it to RTCMTLNSVideoView (no PNG encode/decode).
  private func resolveVideoTrack(
    textureId: NSNumber?,
    trackId: String?,
    isRemote: Bool
  ) -> RTCVideoTrack? {
    guard let plugin = FlutterWebRTCPlugin.sharedSingleton() else { return nil }
    if let tid = textureId,
       let renders = plugin.renders,
       let renderer = renders[tid] {
      if let track = (renderer as AnyObject).value(forKey: "videoTrack") as? RTCVideoTrack {
        return track
      }
    }
    if let id = trackId, !id.isEmpty {
      if isRemote, let track = plugin.remoteTrack(forId: id) as? RTCVideoTrack {
        return track
      }
      if let track = plugin.track(forId: id, peerConnectionId: nil) as? RTCVideoTrack {
        return track
      }
    }
    return nil
  }

  private func attachMiniVideoTracks(args: [String: Any]?) {
    guard miniPanel != nil else { return }
    let wantRemote = args?["wantRemote"] as? Bool ?? false
    let wantLocal = args?["wantLocal"] as? Bool ?? false
    let remoteTid = args?["remoteTextureId"] as? NSNumber
    let localTid = args?["localTextureId"] as? NSNumber
    let remoteTrackId = args?["remoteTrackId"] as? String
    let localTrackId = args?["localTrackId"] as? String

    if wantRemote, let rTrack = resolveVideoTrack(textureId: remoteTid, trackId: remoteTrackId, isRemote: true) {
      remoteMetalView?.attach(track: rTrack)
      remoteMetalView?.isHidden = false
      subtitleLabel?.isHidden = true
    } else {
      remoteMetalView?.detach()
      remoteMetalView?.isHidden = true
      subtitleLabel?.isHidden = false
    }

    if wantLocal, let lTrack = resolveVideoTrack(textureId: localTid, trackId: localTrackId, isRemote: false) {
      localMetalView?.attach(track: lTrack)
      localVideoContainer?.isHidden = false
    } else {
      localMetalView?.detach()
      localVideoContainer?.isHidden = true
    }
  }

  private func detachMiniVideoTracks() {
    remoteMetalView?.detach()
    remoteMetalView?.isHidden = true
    localMetalView?.detach()
    localVideoContainer?.isHidden = true
    subtitleLabel?.isHidden = false
  }

  // MARK: - Floating Mini Call Panel

  private func emitAction(_ action: String) {
    miniChannel?.invokeMethod("onAction", arguments: ["action": action])
  }

  private func defaultMiniPanelFrame() -> NSRect {
    let width: CGFloat = 268
    let height: CGFloat = 158
    if let vf = NSScreen.main?.visibleFrame ?? NSScreen.screens.first?.visibleFrame {
      return NSRect(x: vf.maxX - width - 18, y: vf.maxY - height - 48, width: width, height: height)
    }
    return NSRect(x: 40, y: 40, width: width, height: height)
  }

  private func clampFrameToVisibleScreen(_ rect: NSRect) -> NSRect {
    guard
      let vf = NSScreen.screens.first(where: { $0.visibleFrame.intersects(rect) })?.visibleFrame
        ?? NSScreen.main?.visibleFrame
    else {
      return rect
    }

    let edgeMargin: CGFloat = 16
    let minW: CGFloat = 192
    let minH: CGFloat = 116
    let maxW = min(540.0, max(minW, vf.width - 24))
    let maxH = min(340.0, max(minH, vf.height - 24))

    var clamped = rect
    clamped.size.width = min(max(clamped.size.width, minW), maxW)
    clamped.size.height = min(max(clamped.size.height, minH), maxH)

    let minX = vf.minX + edgeMargin
    let maxX = max(minX, vf.maxX - clamped.width - edgeMargin)
    let minY = vf.minY + edgeMargin
    let maxY = max(minY, vf.maxY - clamped.height - edgeMargin)
    clamped.origin.x = min(max(clamped.origin.x, minX), maxX)
    clamped.origin.y = min(max(clamped.origin.y, minY), maxY)
    return clamped
  }

  private func showMiniPanel(args: [String: Any]?) {
    if miniPanel == nil {
      let initialRect = clampFrameToVisibleScreen(loadSavedFrame() ?? defaultMiniPanelFrame())

      // Frameless floating panel with custom window controls (no OS traffic lights).
      let panel = NSPanel(
        contentRect: initialRect,
        styleMask: [.nonactivatingPanel, .borderless, .resizable],
        backing: .buffered,
        defer: false
      )
      panel.minSize = NSSize(width: 192, height: 116)
      panel.maxSize = NSSize(width: 540, height: 340)
      panel.level = alwaysOnTop ? .floating : .normal
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      panel.isMovableByWindowBackground = true
      panel.hidesOnDeactivate = false
      panel.becomesKeyOnlyIfNeeded = true
      panel.isOpaque = false
      panel.hasShadow = true
      panel.backgroundColor = .clear
      panel.delegate = self

      let content = DraggableOverlayView(frame: NSRect(origin: .zero, size: initialRect.size))
      content.autoresizingMask = [.width, .height]
      content.wantsLayer = true
      content.layer?.backgroundColor = NSColor(red: 0.06, green: 0.09, blue: 0.14, alpha: 0.96).cgColor
      content.layer?.cornerRadius = 16
      content.layer?.borderWidth = 1
      content.layer?.borderColor = NSColor(white: 1.0, alpha: 0.14).cgColor
      content.layer?.masksToBounds = true

      // Inset container keeps rounded border crisp around scaled live video.
      let videoContainer = DraggableOverlayView()
      videoContainer.wantsLayer = true
      videoContainer.layer?.cornerRadius = 16
      videoContainer.layer?.masksToBounds = true
      videoContainer.translatesAutoresizingMaskIntoConstraints = false
      content.addSubview(videoContainer)

      let vidView = MiniSampleBufferVideoView(mirrored: false)
      vidView.isHidden = true
      vidView.translatesAutoresizingMaskIntoConstraints = false
      vidView.onFirstFrame = { [weak self] in
        self?.subtitleLabel?.isHidden = true
      }
      videoContainer.addSubview(vidView)

      // Small rounded PiP rectangle showing own local camera feed inside the mini window.
      let localContainer = DraggableOverlayView()
      localContainer.wantsLayer = true
      localContainer.layer?.backgroundColor = NSColor(red: 0.08, green: 0.11, blue: 0.16, alpha: 0.94).cgColor
      localContainer.layer?.cornerRadius = 8
      localContainer.layer?.borderWidth = 1.0
      localContainer.layer?.borderColor = NSColor(white: 1.0, alpha: 0.30).cgColor
      localContainer.layer?.masksToBounds = true
      localContainer.isHidden = true
      localContainer.translatesAutoresizingMaskIntoConstraints = false

      let localVidView = MiniSampleBufferVideoView(mirrored: false)
      localVidView.translatesAutoresizingMaskIntoConstraints = false
      localContainer.addSubview(localVidView)

      let resizeHandle = MiniResizeHandle()
      resizeHandle.targetPanel = panel
      resizeHandle.onResizeEnd = { [weak self] p in
        self?.snapAndSave(p)
      }
      resizeHandle.translatesAutoresizingMaskIntoConstraints = false

      let topBar = DraggableOverlayView()
      topBar.wantsLayer = true
      topBar.layer?.backgroundColor = NSColor(white: 0.0, alpha: 0.34).cgColor
      topBar.translatesAutoresizingMaskIntoConstraints = false

      let bottomBar = DraggableOverlayView()
      bottomBar.wantsLayer = true
      bottomBar.layer?.backgroundColor = NSColor(white: 0.0, alpha: 0.42).cgColor
      bottomBar.layer?.cornerRadius = 18
      bottomBar.translatesAutoresizingMaskIntoConstraints = false

      // Custom top-right chrome controls (no native OS window buttons).
      let pinBtn = makeMiniChromeButton(symbol: "pin.fill", tooltip: "Pin / Unpin on Top", action: #selector(onPin))
      let retBtn = makeMiniChromeButton(symbol: "arrow.up.left.and.arrow.down.right", tooltip: "Return to Brisk", action: #selector(onReturn))
      let closeBtn = makeMiniChromeButton(symbol: "xmark", tooltip: "Hide mini window", action: #selector(onCloseMini))
      let chromeRow = NSStackView(views: [pinBtn, retBtn, closeBtn])
      chromeRow.orientation = .horizontal
      chromeRow.spacing = 6
      chromeRow.translatesAutoresizingMaskIntoConstraints = false

      let title = NSTextField(labelWithString: "Active Call")
      title.textColor = .white
      title.font = .systemFont(ofSize: 13, weight: .semibold)
      title.alignment = .left
      title.lineBreakMode = .byTruncatingTail
      title.translatesAutoresizingMaskIntoConstraints = false

      let subtitle = NSTextField(labelWithString: "Connecting…")
      subtitle.textColor = NSColor(white: 0.78, alpha: 1.0)
      subtitle.font = .monospacedDigitSystemFont(ofSize: 11, weight: .regular)
      subtitle.alignment = .center
      subtitle.translatesAutoresizingMaskIntoConstraints = false

      let muteBtn = makeIconButton(symbol: "mic.fill", tooltip: "Mute / Unmute", action: #selector(onMute))
      let camBtn = makeIconButton(symbol: "video.fill", tooltip: "Camera On / Off", action: #selector(onCamera))
      let hangBtn = makeIconButton(symbol: "phone.down.fill", tooltip: "Hang Up", action: #selector(onHangUp))
      hangBtn.contentTintColor = .white
      hangBtn.wantsLayer = true
      hangBtn.layer?.backgroundColor = NSColor.systemRed.cgColor
      hangBtn.layer?.cornerRadius = 15

      let row = NSStackView(views: [muteBtn, camBtn, hangBtn])
      row.orientation = .horizontal
      row.spacing = 12
      row.alignment = .centerY
      row.translatesAutoresizingMaskIntoConstraints = false

      topBar.addSubview(title)
      topBar.addSubview(chromeRow)
      bottomBar.addSubview(row)
      content.addSubview(subtitle)
      content.addSubview(localContainer)
      content.addSubview(topBar)
      content.addSubview(bottomBar)
      content.addSubview(resizeHandle)

      NSLayoutConstraint.activate([
        videoContainer.topAnchor.constraint(equalTo: content.topAnchor, constant: 1),
        videoContainer.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -1),
        videoContainer.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 1),
        videoContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -1),

        vidView.topAnchor.constraint(equalTo: videoContainer.topAnchor),
        vidView.bottomAnchor.constraint(equalTo: videoContainer.bottomAnchor),
        vidView.leadingAnchor.constraint(equalTo: videoContainer.leadingAnchor),
        vidView.trailingAnchor.constraint(equalTo: videoContainer.trailingAnchor),

        localContainer.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -8),
        localContainer.bottomAnchor.constraint(equalTo: bottomBar.topAnchor, constant: -6),
        {
          let c = localContainer.widthAnchor.constraint(equalTo: content.widthAnchor, multiplier: 0.28)
          c.priority = .defaultHigh
          return c
        }(),
        localContainer.widthAnchor.constraint(lessThanOrEqualToConstant: 140),
        localContainer.heightAnchor.constraint(equalTo: localContainer.widthAnchor, multiplier: 0.62),

        localVidView.topAnchor.constraint(equalTo: localContainer.topAnchor),
        localVidView.bottomAnchor.constraint(equalTo: localContainer.bottomAnchor),
        localVidView.leadingAnchor.constraint(equalTo: localContainer.leadingAnchor),
        localVidView.trailingAnchor.constraint(equalTo: localContainer.trailingAnchor),

        resizeHandle.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -3),
        resizeHandle.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -3),
        resizeHandle.widthAnchor.constraint(equalToConstant: 16),
        resizeHandle.heightAnchor.constraint(equalToConstant: 16),

        topBar.topAnchor.constraint(equalTo: content.topAnchor),
        topBar.leadingAnchor.constraint(equalTo: content.leadingAnchor),
        topBar.trailingAnchor.constraint(equalTo: content.trailingAnchor),
        topBar.heightAnchor.constraint(equalToConstant: 32),

        title.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
        title.leadingAnchor.constraint(equalTo: topBar.leadingAnchor, constant: 12),
        title.trailingAnchor.constraint(lessThanOrEqualTo: chromeRow.leadingAnchor, constant: -8),
        chromeRow.centerYAnchor.constraint(equalTo: topBar.centerYAnchor),
        chromeRow.trailingAnchor.constraint(equalTo: topBar.trailingAnchor, constant: -10),

        subtitle.centerYAnchor.constraint(equalTo: content.centerYAnchor),
        subtitle.leadingAnchor.constraint(equalTo: content.leadingAnchor, constant: 12),
        subtitle.trailingAnchor.constraint(equalTo: content.trailingAnchor, constant: -12),

        bottomBar.bottomAnchor.constraint(equalTo: content.bottomAnchor, constant: -10),
        bottomBar.centerXAnchor.constraint(equalTo: content.centerXAnchor),
        bottomBar.heightAnchor.constraint(equalToConstant: 38),
        row.centerXAnchor.constraint(equalTo: bottomBar.centerXAnchor),
        row.centerYAnchor.constraint(equalTo: bottomBar.centerYAnchor),
        row.leadingAnchor.constraint(equalTo: bottomBar.leadingAnchor, constant: 12),
        row.trailingAnchor.constraint(equalTo: bottomBar.trailingAnchor, constant: -12),
        hangBtn.widthAnchor.constraint(equalToConstant: 30),
        hangBtn.heightAnchor.constraint(equalToConstant: 30),
      ])

      panel.contentView = content
      panel.setContentSize(initialRect.size)
      panel.setFrame(initialRect, display: true)
      self.miniPanel = panel
      self.titleLabel = title
      self.subtitleLabel = subtitle
      self.remoteMetalView = vidView
      self.localVideoContainer = localContainer
      self.localMetalView = localVidView
      self.muteButton = muteBtn
      self.cameraButton = camBtn
      self.pinButton = pinBtn
    } else if let panel = miniPanel {
      let clamped = clampFrameToVisibleScreen(panel.frame)
      panel.setContentSize(clamped.size)
      panel.setFrame(clamped, display: true)
      saveFrame(clamped)
    }

    updateMiniPanel(args: args)
    miniPanel?.orderFrontRegardless()
  }

  private func makeMiniChromeButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
    let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 22, height: 22))
    btn.isBordered = false
    btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
    btn.contentTintColor = NSColor(white: 0.78, alpha: 1.0)
    btn.toolTip = tooltip
    btn.target = self
    btn.action = action
    return btn
  }

  @objc private func onCloseMini() {
    miniPanel?.orderOut(nil)
  }

  private func updateMiniPanel(args: [String: Any]?) {
    if let title = args?["title"] as? String {
      titleLabel?.stringValue = title
    }
    if let subtitle = args?["subtitle"] as? String {
      subtitleLabel?.stringValue = subtitle
    }
    if let muted = args?["micMuted"] as? Bool {
      muteButton?.image = NSImage(
        systemSymbolName: muted ? "mic.slash.fill" : "mic.fill",
        accessibilityDescription: "Mute"
      )
      muteButton?.contentTintColor = muted ? .systemOrange : .white
    }
    if let camOn = args?["cameraOn"] as? Bool {
      cameraButton?.image = NSImage(
        systemSymbolName: camOn ? "video.fill" : "video.slash.fill",
        accessibilityDescription: "Camera"
      )
      cameraButton?.contentTintColor = camOn ? .white : .systemOrange
    }
    if let aot = args?["alwaysOnTop"] as? Bool {
      alwaysOnTop = aot
      miniPanel?.level = alwaysOnTop ? .floating : .normal
      updatePinButton()
    }
  }

  private func updatePinButton() {
    pinButton?.image = NSImage(
      systemSymbolName: alwaysOnTop ? "pin.fill" : "pin.slash",
      accessibilityDescription: "Always on top"
    )
    pinButton?.contentTintColor = alwaysOnTop ? .systemBlue : .secondaryLabelColor
  }

  private func makeIconButton(symbol: String, tooltip: String, action: Selector) -> NSButton {
    let btn = NSButton(frame: NSRect(x: 0, y: 0, width: 34, height: 34))
    btn.bezelStyle = .circular
    btn.image = NSImage(systemSymbolName: symbol, accessibilityDescription: tooltip)
    btn.contentTintColor = .white
    btn.toolTip = tooltip
    btn.target = self
    btn.action = action
    return btn
  }

  @objc private func onMute() { emitAction("mute") }
  @objc private func onCamera() { emitAction("camera") }
  @objc private func onPin() {
    // Toggle pin state locally on the panel without activating the main window.
    alwaysOnTop = !alwaysOnTop
    miniPanel?.level = alwaysOnTop ? .floating : .normal
    updatePinButton()
    miniPanel?.orderFront(nil)
    emitAction("pin")
  }
  @objc private func onHangUp() { emitAction("hangup") }
  @objc private func onReturn() {
    NSApp.activate(ignoringOtherApps: true)
    self.makeKeyAndOrderFront(nil)
    miniPanel?.orderOut(nil)
    emitAction("return")
  }

  // Snap to nearest screen edge/corner and remember position.
  func windowDidEndLiveResize(_ notification: Notification) {
    if let panel = miniPanel, (notification.object as? NSPanel) === panel {
      snapAndSave(panel)
    }
  }

  func windowDidMove(_ notification: Notification) {
    guard let panel = miniPanel, (notification.object as? NSPanel) === panel else { return }
    saveFrame(panel.frame)
  }

  private func snapAndSave(_ panel: NSPanel) {
    guard let screen = panel.screen ?? NSScreen.main else { return }
    let vf = screen.visibleFrame
    var frame = panel.frame
    let margin: CGFloat = 16
    let snapDist: CGFloat = 48

    if abs(frame.minX - vf.minX) < snapDist { frame.origin.x = vf.minX + margin }
    if abs(vf.maxX - frame.maxX) < snapDist { frame.origin.x = vf.maxX - frame.width - margin }
    if abs(frame.minY - vf.minY) < snapDist { frame.origin.y = vf.minY + margin }
    if abs(vf.maxY - frame.maxY) < snapDist { frame.origin.y = vf.maxY - frame.height - margin }

    frame = clampFrameToVisibleScreen(frame)
    panel.setFrame(frame, display: true, animate: true)
    saveFrame(frame)
  }

  private func saveFrame(_ rect: NSRect) {
    UserDefaults.standard.set(NSStringFromRect(rect), forKey: frameDefaultsKey)
  }

  private func loadSavedFrame() -> NSRect? {
    guard let raw = UserDefaults.standard.string(forKey: frameDefaultsKey) else { return nil }
    let rect = NSRectFromString(raw)
    return (rect.width >= 200 && rect.height >= 100) ? rect : nil
  }
}
