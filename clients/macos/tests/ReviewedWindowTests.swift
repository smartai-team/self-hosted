import AppKit

// Exercises the click guard using generated pixels. No display or input permissions required.
@main struct ReviewedWindowTests {
  static func fixture(_ background: CGFloat, red: Bool = true) -> ReviewedWindow {
    let width = 800
    let height = 600
    let ctx = CGContext(
      data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
      space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    ctx.setFillColor(gray: background, alpha: 1)
    ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
    if red {
      ctx.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
      ctx.fill(CGRect(x: 520, y: 340, width: 200, height: 140))
    }
    let raw = ctx.makeImage()!
    let jpeg = NSBitmapImageRep(cgImage: raw).representation(
      using: .jpeg, properties: [.compressionFactor: 0.68])!
    return ReviewedWindow(
      id: 42, frame: CGRect(x: 100, y: 90, width: width, height: height),
      pixels: NSBitmapImageRep(data: jpeg)!.cgImage!, jpeg: jpeg)
  }
  static func main() throws {
    let sample = fixture(1)
    let identical = fixture(1)
    precondition(sample.matches(identical, x: 775, y: 315))
    precondition(!sample.matches(fixture(1, red: false), x: 775, y: 315))
    precondition(!sample.matches(fixture(0), x: 775, y: 315))
    if CommandLine.arguments.count == 2 {
      try sample.jpeg.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
    }
    print("Matching, changed-target, and changed-window checks passed.")
  }
}
