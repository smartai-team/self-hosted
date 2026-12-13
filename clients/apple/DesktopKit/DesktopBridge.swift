import AppKit
import ScreenCaptureKit

@MainActor @objc(SATMacDesktopController)
final class DesktopBridge: NSObject, SATDesktopBridge {
    private var frame: ReviewedWindow?
    private var target: NSRunningApplication?
    private var version = UUID()
    private var mailSelection: (pid: Int32, window: UInt32, identity: String)?
    private var navigation: [String: AXUIElement] = [:]
    private var taskItem: NSStatusItem?
    private var stop: (() -> Void)?
    required override init() { super.init() }

    func invalidate() {
        version = UUID()
        frame = nil
        target = nil
        mailSelection = nil
        navigation.removeAll()
    }

    func openPrivacySettings(_ permission: String) -> Bool {
        let pane: String
        switch SATMacPermission(rawValue: permission) {
        case .accessibility: pane = "Privacy_Accessibility"
        case .screen: pane = "Privacy_ScreenCapture"
        case .automation: pane = "Privacy_Automation"
        case nil: return false
        }
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?" + pane) else { return false }
        return NSWorkspace.shared.open(url)
    }

    func openTaskApplication(_ name: String, reply: @escaping (Int32, String?) -> Void) {
        // Never resolve a task string as a path or launch a document, URL, or downloaded app.
        let allowed = ["Mail", "TextEdit", "Preview", "Safari", "Calendar", "Notes", "Reminders", "Finder", "Calculator"]
        guard allowed.contains(name) else { return reply(0, "This app needs to be opened manually.") }
        let path: String
        switch name {
        case "Finder": path = "/System/Library/CoreServices/Finder.app"
        case "Safari": path = "/Applications/Safari.app"
        default: path = "/System/Applications/" + name + ".app"
        }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.addsToRecentItems = false
        NSWorkspace.shared.openApplication(at: URL(fileURLWithPath: path), configuration: config) { app, _ in
            Task { @MainActor in reply(app?.processIdentifier ?? 0, app == nil ? "Couldn’t open " + name + "." : nil) }
        }
    }

    func listWindows(_ reply: @escaping ([NSDictionary], String?) -> Void) {
        invalidate()
        let current = version
        if let rows = CGWindowListCopyWindowInfo([.optionOnScreenOnly, .excludeDesktopElements], kCGNullWindowID) as? [[String: Any]] {
            // The window server can expose IDs and owner names without exposing window contents.
            let windows: [NSDictionary] = rows.enumerated().compactMap { rank, row in
                guard row[kCGWindowLayer as String] as? Int == 0,
                      let pid = row[kCGWindowOwnerPID as String] as? Int32, pid != ProcessInfo.processInfo.processIdentifier,
                      let id = row[kCGWindowNumber as String] as? UInt32,
                      let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular,
                      app.bundleIdentifier != Bundle.main.bundleIdentifier,
                      let bounds = row[kCGWindowBounds as String] as? NSDictionary,
                      let rect = CGRect(dictionaryRepresentation: bounds as CFDictionary), rect.width > 1, rect.height > 1,
                      let name = app.localizedName else { return nil }
                let title = row[kCGWindowName as String] as? String
                return ["pid": pid, "id": id, "rank": rank, "app": name, "title": title?.isEmpty == false ? title! : "Window " + String(id),
                        "mail": app.bundleURL?.path == "/System/Applications/Mail.app",
                        "textEdit": app.bundleURL?.path == "/System/Applications/TextEdit.app"]
            }
            return reply(windows, nil)
        }
        Task {
            do {
                guard CGPreflightScreenCaptureAccess() else { return reply([], nil) }
                let items = try await SCShareableContent.excludingDesktopWindows(true, onScreenWindowsOnly: true)
                guard current == version else { return reply([], nil) }
                let rows: [NSDictionary] = items.windows.compactMap { window in
                    guard let owner = window.owningApplication, owner.processID != ProcessInfo.processInfo.processIdentifier,
                          NSRunningApplication(processIdentifier: owner.processID)?.activationPolicy == .regular,
                          window.windowLayer == 0, window.frame.width > 1, window.frame.height > 1 else { return nil }
                    let name = window.title.flatMap { $0.isEmpty ? nil : $0 } ?? owner.applicationName
                    let isMail = NSRunningApplication(processIdentifier: owner.processID)?.bundleURL?.path == "/System/Applications/Mail.app"
                    return ["textEdit": NSRunningApplication(processIdentifier: owner.processID)?.bundleURL?.path == "/System/Applications/TextEdit.app", "mail": isMail, "pid": owner.processID, "id": window.windowID, "app": owner.applicationName, "title": name]
                }
                reply(rows, nil)
            } catch { reply([], error.localizedDescription) }
        }
    }

    func preview(_ pid: Int32, window: UInt32, reply: @escaping (Data?, String?) -> Void) {
        invalidate()
        let current = version
        Task {
            do {
                guard pid != ProcessInfo.processInfo.processIdentifier,
                      let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else {
                    throw WindowFailure.changed
                }
                let captured = try await ReviewedWindow.capture(pid: pid, id: window)
                guard current == version, !app.isTerminated else { throw WindowFailure.changed }
                frame = captured
                target = app
                reply(captured.jpeg, nil)
            } catch { reply(nil, error.localizedDescription) }
        }
    }

    func readMail(_ pid: Int32, window: UInt32, reply: @escaping (String?, String?) -> Void) {
        guard NSRunningApplication(processIdentifier: pid)?.bundleURL?.path == "/System/Applications/Mail.app" else {
            return reply(nil, WindowFailure.changed.localizedDescription)
        }
        do {
            let result = try MailDraft.invoke(window: window)
            mailSelection = (pid, window, result[0])
            reply(result[1], nil)
        } catch { reply(nil, error.localizedDescription) }
    }

    func draftMail(_ pid: Int32, window: UInt32, body: String, authorized: @escaping () -> Bool,
                   reply: @escaping (String?) -> Void) {
        guard authorized(), let selection = mailSelection, selection.pid == pid, selection.window == window,
              NSRunningApplication(processIdentifier: pid)?.bundleURL?.path == "/System/Applications/Mail.app",
              !body.isEmpty, body.count <= 5000 else { return reply(WindowFailure.changed.localizedDescription) }
        mailSelection = nil
        do {
            _ = try MailDraft.invoke(window: window, expected: selection.identity, body: body)
            reply(nil)
        } catch { reply(error.localizedDescription) }
    }

    func showStopControl(_ stop: @escaping () -> Void) {
        hideStopControl()
        self.stop = stop
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.button?.title = "Stop SAT task"
        item.button?.toolTip = "Stop the running Smart AI Teams task"
        item.button?.target = self
        item.button?.action = #selector(stopRequested)
        taskItem = item
    }

    @objc private func stopRequested() { stop?() }

    func hideStopControl() {
        if let taskItem { NSStatusBar.system.removeStatusItem(taskItem) }
        taskItem = nil
        stop = nil
    }

    func fillEmptyDocument(_ text: String, authorized: @escaping () -> Bool, reply: @escaping (String?) -> Void) {
        guard let frame, let target, !target.isTerminated,
              target.bundleURL?.path == "/System/Applications/TextEdit.app",
              !text.isEmpty, text.count <= 5000, authorized() else { return reply(WindowFailure.changed.localizedDescription) }
        do {
            try MailDraft.fillEmptyDocument(window: frame.id, body: text)
            reply(nil)
        } catch { reply(error.localizedDescription) }
    }

    func navigationLabels() -> [String] {
        guard let frame, let target else { return [] }
        navigation = ToolbarNavigation.available(target, frame)
        return navigation.keys.sorted()
    }

    func navigate(_ label: String, authorized: @escaping () -> Bool, reply: @escaping (String?) -> Void) {
        guard let frame, let target, let original = navigation[label], authorized(),
              let live = ToolbarNavigation.available(target, frame)[label], CFEqual(original, live), authorized()
        else { return reply(WindowFailure.changed.localizedDescription) }
        invalidate()
        let status = AXUIElementPerformAction(live, kAXPressAction as CFString)
        reply(status == .success ? nil : WindowFailure.changed.localizedDescription)
    }

    func scroll(_ direction: Int, authorized: @escaping () -> Bool, reply: @escaping (String?) -> Void) {
        guard let frame, let target, [-1, 1].contains(direction) else { return reply(WindowFailure.changed.localizedDescription) }
        let current = version
        self.frame = nil
        self.target = nil
        Task {
            do {
                try await frame.applyPointer(x: 500, y: 500, app: target, scroll: direction,
                    isCurrent: { self.version == current && authorized() })
                reply(nil)
            } catch { reply(error.localizedDescription) }
        }
    }

    func apply(_ x: Int, y: Int, authorized: @escaping () -> Bool, reply: @escaping (String?) -> Void) {
        guard let frame, let target else { return reply(WindowFailure.changed.localizedDescription) }
        self.frame = nil
        self.target = nil
        let current = version
        Task {
            do {
                try await frame.applyClick(x: x, y: y, app: target, isCurrent: { self.version == current && authorized() })
                reply(nil)
            } catch { reply(error.localizedDescription) }
        }
    }
}
