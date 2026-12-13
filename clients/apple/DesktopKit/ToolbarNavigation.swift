import AppKit

/// Limit unattended presses to native navigation buttons in known system app toolbars.
/// A document, web page, or model cannot designate its own controls as trusted.
@MainActor
enum ToolbarNavigation {
    private static let buttonsByPath: [String: Set<String>] = [
        "/System/Applications/Preview.app": ["Zoom In", "Zoom Out", "Next Page", "Previous Page"],
        "/System/Library/CoreServices/Finder.app": ["Back", "Forward", "Go back", "Go forward"],
        "/System/Applications/Mail.app": ["Next Message", "Previous Message"]
    ]
    private static func attribute(_ node: AXUIElement, _ key: String) -> CFTypeRef? {
        var value: CFTypeRef?
        return AXUIElementCopyAttributeValue(node, key as CFString, &value) == .success ? value : nil
    }
    private static func bounds(_ node: AXUIElement) -> CGRect? {
        guard let pos = attribute(node, "AXPosition"), CFGetTypeID(pos) == AXValueGetTypeID(),
              let size = attribute(node, "AXSize"), CFGetTypeID(size) == AXValueGetTypeID() else { return nil }
        var p = CGPoint.zero, s = CGSize.zero
        guard AXValueGetValue(pos as! AXValue, .cgPoint, &p), AXValueGetValue(size as! AXValue, .cgSize, &s) else { return nil }
        return CGRect(origin: p, size: s)
    }
    static func available(_ app: NSRunningApplication, _ frame: ReviewedWindow) -> [String: AXUIElement] {
        guard AXIsProcessTrusted(), !app.isTerminated, let path = app.bundleURL?.path, let allowed = buttonsByPath[path] else { return [:] }
        let pid = app.processIdentifier
        let cg = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] ?? []
        let matching = cg.filter { row in
            guard row[kCGWindowOwnerPID as String] as? Int == Int(pid), let b = row[kCGWindowBounds as String] as? NSDictionary else { return false }
            return CGRect(dictionaryRepresentation: b as CFDictionary) == frame.frame
        }
        guard matching.count == 1, matching[0][kCGWindowNumber as String] as? UInt32 == frame.id else { return [:] }
        let owner = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(owner, 0.25)
        let windows = (attribute(owner, "AXWindows") as? [AXUIElement] ?? []).filter { bounds($0) == frame.frame }
        guard windows.count == 1, let children = attribute(windows[0], "AXChildren") as? [AXUIElement] else { return [:] }
        let bars = children.filter { attribute($0, "AXRole") as? String == "AXToolbar" }
        var queue = bars, found: [String: AXUIElement] = [:], ambiguous: Set<String> = []
        var index = 0
        let deadline = ContinuousClock.now.advanced(by: .milliseconds(500))
        while index < queue.count, index < 80, ContinuousClock.now < deadline {
            let node = queue[index]
            index += 1
            let role = attribute(node, "AXRole") as? String
            if role == "AXButton", attribute(node, "AXEnabled") as? Bool == true {
                for key in ["AXTitle", "AXDescription"] {
                    guard let name = attribute(node, key) as? String, allowed.contains(name) else { continue }
                    if found[name] != nil { ambiguous.insert(name) } else { found[name] = node }
                    break
                }
            } else if ["AXGroup", "AXToolbar"].contains(role) {
                queue += (attribute(node, "AXChildren") as? [AXUIElement] ?? []).prefix(80)
            }
        }
        for label in ambiguous { found.removeValue(forKey: label) }
        return found
    }
}
