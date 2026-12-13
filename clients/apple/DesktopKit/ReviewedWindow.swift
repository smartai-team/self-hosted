import AppKit
import ApplicationServices
import ScreenCaptureKit

struct WindowChoice: Identifiable {
  let id: CGWindowID
  let title: String
}
enum WindowFailure: String, LocalizedError {
  case permission =
    "Allow Screen Recording for Smart AI Teams in macOS Privacy & Security, then reopen Smart AI Teams if requested."
  case changed = "The selected window or its contents changed. Preview it again."
  case covered =
    "The intended window is covered or is no longer frontmost. Bring it into view and preview it again."
  case input = "Enable Accessibility for Smart AI Teams before applying a click."
  case capture = "The selected window could not be captured."
  var errorDescription: String? { rawValue }
}
struct ReviewedWindow {
  let id: CGWindowID
  let frame: CGRect
  let pixels: CGImage
  let jpeg: Data

  @MainActor static func windows(for pid: pid_t, requestPermission: Bool = false) async throws
    -> [SCWindow]
  {
    guard CGPreflightScreenCaptureAccess() || (requestPermission && CGRequestScreenCaptureAccess())
    else {
      throw WindowFailure.permission
    }
    let data = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
    return data.windows.filter {
      $0.owningApplication?.processID == pid && $0.windowLayer == 0 && $0.frame.width > 1
        && $0.frame.height > 1
    }
  }
  @MainActor static func capture(pid: pid_t, id: CGWindowID) async throws -> Self {
    guard let w = try await windows(for: pid, requestPermission: true).first(where: { $0.windowID == id }) else {
      throw WindowFailure.changed
    }
    let cfg = SCStreamConfiguration()
    let scale = min(1, 1024 / max(w.frame.width, w.frame.height))
    cfg.width = max(1, Int(w.frame.width * scale))
    cfg.height = max(1, Int(w.frame.height * scale))
    cfg.showsCursor = false
    cfg.ignoreShadowsSingleWindow = true
    let source = try await SCScreenshotManager.captureImage(
      contentFilter: SCContentFilter(desktopIndependentWindow: w), configuration: cfg)
    guard
      let jpeg = NSBitmapImageRep(cgImage: source).representation(
        using: .jpeg, properties: [.compressionFactor: 0.68]), jpeg.count < 745000,
      let decoded = NSBitmapImageRep(data: jpeg)?.cgImage
    else { throw WindowFailure.capture }
    // The owner sees the same JPEG the planner would receive.
    return Self(id: id, frame: w.frame, pixels: decoded, jpeg: jpeg)
  }
  func patch(x: Int, y: Int) -> [UInt8]? {
    let px = CGFloat(x) * CGFloat(pixels.width) / 1000
    let py = CGFloat(y) * CGFloat(pixels.height) / 1000
    let extent = CGRect(x: 0, y: 0, width: pixels.width, height: pixels.height)
    guard
      let crop = pixels.cropping(
        to: CGRect(x: px - 18, y: py - 18, width: 36, height: 36).intersection(extent))
    else { return nil }
    return samples(crop)
  }
  private func samples(_ image: CGImage) -> [UInt8]? {
    var bytes = [UInt8](repeating: 0, count: 16 * 16 * 4)
    let ok = bytes.withUnsafeMutableBytes { buffer -> Bool in
      guard
        let ctx = CGContext(
          data: buffer.baseAddress, width: 16, height: 16, bitsPerComponent: 8, bytesPerRow: 64,
          space: CGColorSpaceCreateDeviceRGB(),
          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
      else { return false }
      ctx.draw(image, in: CGRect(x: 0, y: 0, width: 16, height: 16))
      return true
    }
    return ok ? bytes : nil
  }
  func matches(_ fresh: Self, x: Int, y: Int) -> Bool {
    guard id == fresh.id, frame.size == fresh.frame.size, pixels.width == fresh.pixels.width,
      pixels.height == fresh.pixels.height,
      let before = patch(x: x, y: y), let after = fresh.patch(x: x, y: y),
      zip(before, after).allSatisfy({ abs(Int($0.0) - Int($0.1)) <= 10 }),
      let overall = samples(pixels), let recent = samples(fresh.pixels)
    else { return false }
    let delta = zip(overall, recent).reduce(0) { $0 + abs(Int($1.0) - Int($1.1)) }
    return delta < overall.count * 5
  }
  @MainActor func applyClick(x: Int, y: Int, app: NSRunningApplication, isCurrent: () -> Bool)
    async throws
  {
    try await applyPointer(x: x, y: y, app: app, scroll: nil, isCurrent: isCurrent)
  }
  @MainActor func applyPointer(x: Int, y: Int, app: NSRunningApplication, scroll: Int?, isCurrent: () -> Bool) async throws {
    guard AXIsProcessTrusted() else { throw WindowFailure.input }
    guard isCurrent(), (0..<1000).contains(x), (0..<1000).contains(y), !app.isTerminated else {
      throw WindowFailure.changed
    }
    app.activate(options: [])
    try await Task.sleep(for: .milliseconds(250))
    let fresh = try await Self.capture(pid: app.processIdentifier, id: id)
    guard isCurrent(), !app.isTerminated, matches(fresh, x: x, y: y) else {
      throw WindowFailure.changed
    }
    let point = CGPoint(
      x: fresh.frame.minX + CGFloat(x) * fresh.frame.width / 1000,
      y: fresh.frame.minY + CGFloat(y) * fresh.frame.height / 1000)
    guard NSWorkspace.shared.frontmostApplication?.processIdentifier == app.processIdentifier else {
      throw WindowFailure.covered
    }
    let windows =
      CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID)
      as? [[String: Any]] ?? []
    let hit = windows.first { row in
      guard let bounds = row[kCGWindowBounds as String] as? NSDictionary,
        let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary),
        let alpha = row[kCGWindowAlpha as String] as? Double, alpha > 0
      else { return false }
      return rect.contains(point)
    }
    guard hit?[kCGWindowNumber as String] as? CGWindowID == id,
      hit?[kCGWindowOwnerPID as String] as? Int == Int(app.processIdentifier),
      let hitBounds = hit?[kCGWindowBounds as String] as? NSDictionary,
      CGRect(dictionaryRepresentation: hitBounds as CFDictionary) == fresh.frame
    else { throw WindowFailure.covered }
    if let scroll {
      guard let event = CGEvent(scrollWheelEvent2Source: nil, units: .line, wheelCount: 1,
                                wheel1: Int32(-scroll * 6), wheel2: 0, wheel3: 0) else { throw WindowFailure.input }
      event.location = point
      event.postToPid(app.processIdentifier)
      return
    }
    guard
      let down = CGEvent(
        mouseEventSource: nil, mouseType: .leftMouseDown, mouseCursorPosition: point,
        mouseButton: .left),
      let up = CGEvent(
        mouseEventSource: nil, mouseType: .leftMouseUp, mouseCursorPosition: point,
        mouseButton: .left)
    else { throw WindowFailure.covered }
    // Address the selected process; never post a global event to a replacement app.
    down.postToPid(app.processIdentifier)
    up.postToPid(app.processIdentifier)
  }
}
