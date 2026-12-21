import Cocoa
import CoreImage
import CoreMedia
import FlutterMacOS
import ScreenCaptureKit

class MainFlutterWindow: NSWindow {
  private var captureBridge: QueyanCaptureBridge?
  override func awakeFromNib() {
    let controller = FlutterViewController()
    let original = frame
    contentViewController = controller
    setFrame(NSRect(origin: original.origin, size: NSSize(width: 1180, height: 820)), display: true)
    minSize = NSSize(width: 760, height: 620)
    title = "雀研 · 麻将学习机"
    RegisterGeneratedPlugins(registry: controller)
    captureBridge = QueyanCaptureBridge(messenger: controller.engine.binaryMessenger)
    super.awakeFromNib()
    title = "雀研 · 麻将学习机"
  }
}

/// Captures only the selected window. The Dart coordinator controls frame cadence,
/// so no hidden recording or capture continues after stopCapture.
final class QueyanCaptureBridge: NSObject {
  private var windowPicker: AnyObject?
  private var pickedFilter: AnyObject?
  private var windowStream: AnyObject?
  private let channel: FlutterMethodChannel
  private var selectedID: CGWindowID?
  private var generation = 0
  private var busy = false
  private var lastWindowFrame: CGRect?
  private var overlay: NSPanel?
  private var overlayText: NSTextField?
  private var overlayTitle: NSTextField?

  init(messenger: FlutterBinaryMessenger) {
    channel = FlutterMethodChannel(name: "queyan/capture", binaryMessenger: messenger)
    super.init()
    channel.setMethodCallHandler { [weak self] call, result in
      guard let self else { result(FlutterError(code: "CLOSED", message: "窗口已关闭", details: nil)); return }
      self.handle(call, result)
    }
  }

  private func handle(_ call: FlutterMethodCall, _ result: @escaping FlutterResult) {
    let args = call.arguments as? [String: Any] ?? [:]
    switch call.method {
    case "permissionStatus": result(CGPreflightScreenCaptureAccess())
    case "requestPermission": result(CGRequestScreenCaptureAccess())
    case "openPermissionSettings":
      if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") { NSWorkspace.shared.open(url) }
      result(nil)
    case "pickWindow":
      if #available(macOS 14.0, *) {
        let selection = WindowSelection()
        windowPicker = selection
        selection.present { filter, error in
          self.windowPicker = nil
          self.pickedFilter = filter
          if let error { result(self.failure(error)) } else { result(filter != nil) }
        }
      } else { result(unsupported()) }
    case "listWindows":
      guard permission(result) else { return }
      if #available(macOS 14.0, *) {
        SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, error in
          DispatchQueue.main.async {
            if let error { result(self.failure(error)); return }
            let windows = (content?.windows ?? []).filter { $0.windowLayer == 0 && $0.frame.width > 80 && $0.frame.height > 80 && $0.owningApplication?.processID != ProcessInfo.processInfo.processIdentifier }
            result(windows.map { w in ["id": Int(w.windowID), "title": w.title ?? "未命名窗口", "app": w.owningApplication?.applicationName ?? "", "width": w.frame.width, "height": w.frame.height] as [String: Any] })
          }
        }
      } else { result(unsupported()) }
    case "startCapture":
      if #available(macOS 14.0, *), (args["windowId"] as? NSNumber)?.intValue == 0, let filter = pickedFilter as? SCContentFilter {
        selectedID = nil
        generation += 1
        let epoch = generation
        let capture = PickedWindowStream()
        windowStream = capture
        capture.start(filter) { error in
          guard self.generation == epoch else { result(FlutterError(code: "CANCELLED", message: "读取已停止", details: nil)); return }
          if let error { capture.stop(); self.windowStream = nil; result(self.failure(error)) } else { result(true) }
        }
        return
      }
      pickedFilter = nil
      guard permission(result) else { return }
      guard let id = args["windowId"] as? NSNumber, id.int64Value > 0, id.int64Value <= Int64(UInt32.max) else { result(FlutterError(code: "INVALID_WINDOW", message: "请选择游戏窗口", details: nil)); return }
      selectedID = CGWindowID(id.uint32Value); generation += 1; overlay?.orderOut(nil); result(true)
    case "stopCapture":
      if #available(macOS 14.0, *) {
        (windowStream as? PickedWindowStream)?.stop()
        SCContentSharingPicker.shared.isActive = false
      }
      windowStream = nil
      pickedFilter = nil
      selectedID = nil; generation += 1; overlay?.orderOut(nil); result(nil)
    case "captureFrame": capture(result)
    case "showOverlay", "updateOverlay": showOverlay(args); result(nil)
    case "hideOverlay": overlay?.orderOut(nil); result(nil)
    default: result(FlutterMethodNotImplemented)
    }
  }

  private func permission(_ result: FlutterResult) -> Bool {
    guard CGPreflightScreenCaptureAccess() else {
      result(FlutterError(code: "PERMISSION_REQUIRED", message: "请在系统设置中允许雀研录制屏幕，然后重新打开应用。", details: nil)); return false
    }
    return true
  }
  private func unsupported() -> FlutterError { FlutterError(code: "UNSUPPORTED_OS", message: "自动读屏需要 macOS 14 或更新版本", details: nil) }
  private func failure(_ error: Error) -> FlutterError {
    overlay?.orderOut(nil)
    return FlutterError(code: "CAPTURE_FAILED", message: error.localizedDescription, details: nil)
  }

  private func capture(_ result: @escaping FlutterResult) {
    if #available(macOS 14.0, *), let capture = windowStream as? PickedWindowStream {
      capture.frame(result)
      return
    }
    guard permission(result) else { return }
    guard let id = selectedID else { result(FlutterError(code: "NOT_STARTED", message: "尚未开始读取", details: nil)); return }
    guard !busy else { result(FlutterError(code: "BUSY", message: "上一帧尚未完成", details: nil)); return }
    guard #available(macOS 14.0, *) else { result(unsupported()); return }
    busy = true
    let epoch = generation
    SCShareableContent.getExcludingDesktopWindows(true, onScreenWindowsOnly: true) { content, error in
      DispatchQueue.main.async {
        guard epoch == self.generation else { self.busy = false; result(FlutterError(code: "CANCELLED", message: "读取已停止", details: nil)); return }
        if let error { self.busy = false; result(self.failure(error)); return }
        guard let window = content?.windows.first(where: { $0.windowID == id && $0.isOnScreen }) else {
          self.busy = false; self.overlay?.orderOut(nil)
          result(FlutterError(code: "WINDOW_UNAVAILABLE", message: "游戏窗口已关闭或最小化，请重新选择", details: nil)); return
        }
        self.lastWindowFrame = window.frame
        let filter = SCContentFilter(desktopIndependentWindow: window)
        self.takeScreenshot(filter, size: window.frame.size, epoch: epoch, result: result)
      }
    }
  }

  @available(macOS 14.0, *)
  private func takeScreenshot(_ filter: SCContentFilter, size: CGSize, epoch: Int, result: @escaping FlutterResult) {
    let config = SCStreamConfiguration()
    let scale = min(2, 2560 / max(1, size.width))
    config.width = max(1, Int(size.width * scale))
    config.height = max(1, Int(size.height * scale))
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    SCScreenshotManager.captureImage(contentFilter: filter, configuration: config) { image, error in
      DispatchQueue.main.async {
        self.busy = false
        guard epoch == self.generation else { result(FlutterError(code: "CANCELLED", message: "读取已停止", details: nil)); return }
        if let error { result(self.failure(error)); return }
        guard let image, let png = NSBitmapImageRep(cgImage: image).representation(using: .png, properties: [:]) else { result(FlutterError(code: "EMPTY_FRAME", message: "截图为空", details: nil)); return }
        result(FlutterStandardTypedData(bytes: png))
      }
    }
  }

  private func showOverlay(_ args: [String: Any]) {
    if overlay == nil {
      let panel = NSPanel(contentRect: NSRect(x: 100, y: 100, width: 320, height: 142), styleMask: [.titled, .closable, .resizable, .nonactivatingPanel], backing: .buffered, defer: false)
      panel.title = "雀研 · 实时建议"
      panel.level = .floating
      panel.isReleasedWhenClosed = false
      panel.hidesOnDeactivate = false
      panel.isMovableByWindowBackground = true
      panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
      panel.minSize = NSSize(width: 280, height: 158)
      let effect = NSVisualEffectView(frame: panel.contentView!.bounds)
      effect.material = .hudWindow; effect.blendingMode = .behindWindow; effect.state = .active
      effect.autoresizingMask = [.width, .height]
      let title = NSTextField(labelWithString: "等待识别")
      title.font = .systemFont(ofSize: 23, weight: .semibold)
      title.textColor = .labelColor
      let body = NSTextField(wrappingLabelWithString: "")
      body.font = .systemFont(ofSize: 16); body.textColor = .secondaryLabelColor
      for label in [title, body] { label.translatesAutoresizingMaskIntoConstraints = false; effect.addSubview(label) }
      NSLayoutConstraint.activate([title.leadingAnchor.constraint(equalTo: effect.leadingAnchor, constant: 22),title.topAnchor.constraint(equalTo: effect.topAnchor, constant: 22), title.trailingAnchor.constraint(equalTo: effect.trailingAnchor, constant: -22),body.leadingAnchor.constraint(equalTo: title.leadingAnchor),body.trailingAnchor.constraint(equalTo: title.trailingAnchor),body.topAnchor.constraint(equalTo: title.bottomAnchor, constant: 10),body.bottomAnchor.constraint(lessThanOrEqualTo: effect.bottomAnchor, constant: -14)])
      if let frame = lastWindowFrame, let screen = NSScreen.main {
        let visible = screen.visibleFrame
        let x = min(max(visible.minX, frame.maxX + 12), visible.maxX - panel.frame.width)
        let y = min(max(visible.minY, screen.frame.maxY - frame.midY - panel.frame.height / 2), visible.maxY - panel.frame.height)
        panel.setFrameOrigin(NSPoint(x: x, y: y))
      }
      panel.contentView = effect; overlay = panel; overlayText = body; overlayTitle = title
    }
    let status = args["title"] as? String ?? "实时建议"
    let message = args["text"] as? String ?? "等待识别"
    let lines = message.split(separator: "\n", maxSplits: 1)
    let hasChoice = message.hasPrefix("首选打 ") && lines.count == 2
    overlayTitle?.stringValue = hasChoice ? String(lines[0]) : status
    overlayTitle?.font = .systemFont(ofSize: hasChoice ? 28 : 19, weight: .semibold)
    overlayText?.stringValue = hasChoice ? String(lines[1]) : message
    // Expand only when a long instruction would be clipped. Keep the top edge
    // anchored and preserve a larger size chosen by the player.
    if let panel = overlay, let body = overlayText, let content = panel.contentView {
      body.preferredMaxLayoutWidth = content.bounds.width - 44
      content.layoutSubtreeIfNeeded()
      let extra = ceil(content.fittingSize.height - content.bounds.height)
      if extra > 0 {
        var frame = panel.frame
        frame.origin.y -= extra
        frame.size.height += extra
        panel.setFrame(frame, display: true)
      }
    }
    overlay?.orderFrontRegardless()
  }
}


@available(macOS 14.0, *)
private final class WindowSelection: NSObject, SCContentSharingPickerObserver {
  private var completion: ((SCContentFilter?, Error?) -> Void)?
  func present(_ completion: @escaping (SCContentFilter?, Error?) -> Void) {
    self.completion = completion
    let picker = SCContentSharingPicker.shared
    var config = SCContentSharingPickerConfiguration()
    config.allowedPickerModes = [.singleWindow]
    if let id = Bundle.main.bundleIdentifier { config.excludedBundleIDs = [id] }
    picker.defaultConfiguration = config
    picker.add(self)
    picker.isActive = true
    picker.present(using: .window)
  }
  private func finish(_ filter: SCContentFilter?, _ error: Error?) {
    DispatchQueue.main.async {
      let picker = SCContentSharingPicker.shared
      picker.remove(self)
      if filter == nil { picker.isActive = false }
      let callback = self.completion
      self.completion = nil
      callback?(filter, error)
    }
  }
  func contentSharingPicker(_ picker: SCContentSharingPicker, didCancelFor stream: SCStream?) { finish(nil, nil) }
  func contentSharingPicker(_ picker: SCContentSharingPicker, didUpdateWith filter: SCContentFilter, for stream: SCStream?) { finish(filter, nil) }
  func contentSharingPickerStartDidFailWithError(_ error: Error) { finish(nil, error) }
}

@available(macOS 14.0, *)
private final class PickedWindowStream: NSObject, SCStreamOutput, SCStreamDelegate {
  private var stream: SCStream?
  private var image: CVPixelBuffer?
  private var delivered = false
  private var stopped: Error?
  private let context = CIContext()

  func start(_ filter: SCContentFilter, completion: @escaping (Error?) -> Void) {
    let size = filter.contentRect.size
    let scale = min(CGFloat(filter.pointPixelScale), 2560 / max(1, size.width))
    let config = SCStreamConfiguration()
    config.width = max(1, Int(size.width * scale))
    config.height = max(1, Int(size.height * scale))
    config.minimumFrameInterval = CMTime(value: 1, timescale: 5)
    config.pixelFormat = kCVPixelFormatType_32BGRA
    config.showsCursor = false
    config.ignoreShadowsSingleWindow = true
    let session = SCStream(filter: filter, configuration: config, delegate: self)
    stream = session
    do {
      try session.addStreamOutput(self, type: .screen, sampleHandlerQueue: .main)
      session.startCapture { error in DispatchQueue.main.async { completion(error) } }
    } catch { completion(error) }
  }

  func stream(_ stream: SCStream, didOutputSampleBuffer sample: CMSampleBuffer, of type: SCStreamOutputType) {
    guard stream === self.stream, type == .screen, sample.isValid,
          let attachments = CMSampleBufferGetSampleAttachmentsArray(sample, createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
          let raw = attachments.first?[.status] as? Int, let status = SCFrameStatus(rawValue: raw) else { return }
    if status == .complete { image = sample.imageBuffer; delivered = false }
    else if status != .idle { image = nil }
  }
  func stream(_ stream: SCStream, didStopWithError error: Error) {
    DispatchQueue.main.async {
      guard stream === self.stream else { return }
      self.image = nil
      self.stopped = error
    }
  }
  func frame(_ result: FlutterResult) {
    if let stopped { result(FlutterError(code: "STOPPED", message: stopped.localizedDescription, details: nil)); return }
    guard let image else { result(FlutterError(code: "EMPTY_FRAME", message: "等待共享窗口画面", details: nil)); return }
    if delivered { result(FlutterError(code: "NO_FRAME", message: "等待新画面", details: nil)); return }
    let ci = CIImage(cvPixelBuffer: image)
    guard let cg = context.createCGImage(ci, from: ci.extent), let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
      result(FlutterError(code: "EMPTY_FRAME", message: "无法读取共享窗口画面", details: nil)); return
    }
    delivered = true
    result(FlutterStandardTypedData(bytes: png))
  }
  func stop() {
    let session = stream
    stream = nil
    image = nil
    session?.stopCapture(completionHandler: { _ in })
  }
}
