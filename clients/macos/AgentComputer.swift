import AppKit
import ApplicationServices
import SwiftUI

private struct Control: Codable, Equatable {
  let id: Int
  let role: String
  let label: String
  let press: Bool
  let write: Bool
}
private struct Proposal: Decodable {
  struct Action: Decodable {
    let kind: String
    let target: Int?
    let x: Int?
    let y: Int?
    let text: String?
    let message: String?
  }
  let id: String
  let action: Action
}
private enum ControlError: String, LocalizedError {
  case target = "Choose a running app with an accessible window."
  case permissions = "Allow SAT Agent Computer under Privacy & Security → Accessibility."
  case stale = "The app or control changed. Request a new step."
  case connection =
    "Enter the HTTPS workspace address and pairing key. HTTP is supported on loopback."
  case rejected = "The workspace declined the request. Check your pairing and request a fresh step."
  case unsupported = "This app did not accept the accessibility action."
  var errorDescription: String? { rawValue }
}
private func attribute(_ node: AXUIElement, _ key: CFString) -> CFTypeRef? {
  var value: CFTypeRef?
  guard AXUIElementCopyAttributeValue(node, key, &value) == .success else { return nil }
  return value
}
private struct Tree {
  let window: AXUIElement
  var controls: [Control] = []
  var nodes: [AXUIElement] = []
  init(pid: pid_t) throws {
    guard AXIsProcessTrusted() else { throw ControlError.permissions }
    let app = AXUIElementCreateApplication(pid)
    AXUIElementSetMessagingTimeout(app, 0.4)
    guard let w = attribute(app, kAXFocusedWindowAttribute as CFString),
      CFGetTypeID(w) == AXUIElementGetTypeID()
    else { throw ControlError.target }
    window = w as! AXUIElement
    let deadline = ContinuousClock.now.advanced(by: .seconds(2))
    var queue = [window]
    var cursor = 0
    while cursor < queue.count && cursor < 450 && controls.count < 120
      && ContinuousClock.now < deadline
    {
      let node = queue[cursor]
      cursor += 1
      AXUIElementSetMessagingTimeout(node, 0.2)
      let role = attribute(node, kAXRoleAttribute as CFString) as? String ?? ""
      let subrole = attribute(node, kAXSubroleAttribute as CFString) as? String ?? ""
      if subrole.localizedCaseInsensitiveContains("secure") { continue }
      if let children = attribute(node, kAXChildrenAttribute as CFString) as? [AXUIElement] {
        queue.append(contentsOf: children.prefix(max(0, 450 - queue.count)))
      }
      let title = attribute(node, kAXTitleAttribute as CFString) as? String
      let desc = attribute(node, kAXDescriptionAttribute as CFString) as? String
      let label = String((title?.isEmpty == false ? title! : desc ?? "").prefix(160))
      var actions: CFArray?
      AXUIElementCopyActionNames(node, &actions)
      let enabled =
        (attribute(node, kAXEnabledAttribute as CFString) as? NSNumber)?.boolValue ?? true
      let press = enabled && (actions as? [String])?.contains(kAXPressAction as String) == true
      var editable = DarwinBoolean(false)
      let write =
        enabled && ["AXTextField", "AXTextArea", "AXComboBox"].contains(role)
        && AXUIElementIsAttributeSettable(node, kAXValueAttribute as CFString, &editable)
          == .success
        && editable.boolValue
      if press || write || !label.isEmpty {
        controls.append(
          Control(id: controls.count, role: role, label: label, press: press, write: write))
        nodes.append(node)
      }
    }
  }
}
// Refuse redirects so the pairing credential stays on its configured origin.
private final class NoRedirect: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
  func urlSession(
    _ session: URLSession, task: URLSessionTask,
    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
    completionHandler: @escaping (URLRequest?) -> Void
  ) { completionHandler(nil) }
}
@MainActor private final class Controller: ObservableObject {
  @Published var apps: [NSRunningApplication] = []
  @Published var pid: pid_t = 0 {
    didSet {
      choices = []
      windowID = 0
      invalidate()
    }
  }
  @Published var address = "http://127.0.0.1:3780" { didSet { invalidate() } }
  @Published var key = "" { didSet { invalidate() } }
  @Published var task = "" { didSet { invalidate() } }
  @Published var detail = ""
  @Published var handoffRun: String?
  @Published var busy = false
  @Published var review = ""
  @Published var choices: [WindowChoice] = []
  @Published var windowID: CGWindowID = 0 { didSet { invalidate() } }
  @Published var preview: ReviewedWindow?
  @Published var marker: CGPoint?
  private var click: (Proposal, ReviewedWindow, NSRunningApplication, Date)?
  private var completed: [String] = []
  private var lastTask = ""
  private var generation = UUID()
  private var pending: (Proposal, Tree, NSRunningApplication)?
  private let http = URLSession(
    configuration: .ephemeral, delegate: NoRedirect(), delegateQueue: nil)
  func invalidate() {
    generation = UUID()
    pending = nil
    click = nil
    preview = nil
    marker = nil
    review = ""
    busy = false
  }
  func refresh() {
    apps = NSWorkspace.shared.runningApplications.filter {
      $0.activationPolicy == .regular
        && $0.processIdentifier != ProcessInfo.processInfo.processIdentifier
    }.sorted { ($0.localizedName ?? "") < ($1.localizedName ?? "") }
  }
  func permissions() {
    let options = ["AXTrustedCheckOptionPrompt": true] as CFDictionary
    _ = AXIsProcessTrustedWithOptions(options)
    detail =
      AXIsProcessTrusted()
      ? "Accessibility enabled." : "Enable this companion in System Settings, then return here."
  }
  func disconnect() {
    handoffRun = nil
    invalidate()
    completed = []
    lastTask = ""
    key = ""
    detail = "Disconnected."
  }
  private func request(_ endpoint: String, _ body: [String: Any]) async throws -> Data {
    guard var parts = URLComponents(string: address), let host = parts.host, parts.user == nil,
      parts.password == nil, parts.query == nil, parts.fragment == nil,
      ["", "/"].contains(parts.path),
      parts.scheme == "https"
        || (parts.scheme == "http" && ["127.0.0.1", "localhost", "[::1]"].contains(host)),
      !key.isEmpty
    else { throw ControlError.connection }
    parts.path = "/api/computer/" + endpoint
    guard let url = parts.url else { throw ControlError.connection }
    var req = URLRequest(url: url, timeoutInterval: 120)
    req.httpMethod = "POST"
    req.setValue("Bearer " + key, forHTTPHeaderField: "Authorization")
    req.setValue("application/json", forHTTPHeaderField: "Content-Type")
    req.httpBody = try JSONSerialization.data(withJSONObject: body)
    let (data, response) = try await http.data(for: req)
    guard let response = response as? HTTPURLResponse, (200..<300).contains(response.statusCode)
    else { throw ControlError.rejected }
    return data
  }
  func handoff(finish: Bool) async {
    invalidate()
    let version = generation
    busy = true
    defer { if generation == version { busy = false } }
    do {
      let body: [String: Any] = finish ? ["finish": handoffRun ?? ""] : [:]
      let data = try await request("handoff", body)
      guard generation == version,
        let job = try JSONSerialization.jsonObject(with: data) as? [String: Any]
      else { return }
      if finish {
        handoffRun = nil
        detail = "Marked finished in the workspace."
      } else {
        task = job["task"] as? String ?? ""
        handoffRun = job["run"] as? String
        detail = "Task loaded. Choose an app and request a step when ready."
      }
    } catch { if generation == version { detail = error.localizedDescription } }
  }
  func listWindows() async {
    invalidate()
    let version = generation
    busy = true
    defer { if generation == version { busy = false } }
    do {
      let available = try await ReviewedWindow.windows(for: pid, requestPermission: true)
      guard version == generation else { return }
      choices = available.map {
        WindowChoice(
          id: $0.windowID,
          title: $0.title?.isEmpty == false ? $0.title! : "Window " + String($0.windowID))
      }
      windowID = choices.count == 1 ? choices[0].id : 0
      detail =
        choices.isEmpty ? "No visible window for this app." : "Choose a window to preview locally."
    } catch { if version == generation { detail = error.localizedDescription } }
  }
  func capturePreview() async {
    invalidate()
    let version = generation
    busy = true
    defer { if generation == version { busy = false } }
    do {
      let frame = try await ReviewedWindow.capture(pid: pid, id: windowID)
      if version == generation {
        preview = frame
        detail = "Local preview. Review it before sharing with your paired workspace."
      }
    } catch { if version == generation { detail = error.localizedDescription } }
  }
  func sharePreview() async {
    guard let preview, let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated
    else { return }
    let version = generation
    busy = true
    defer { if generation == version { busy = false } }
    do {
      let data = try await request(
        "next",
        [
          "surface": "desktop", "task": task, "app": app.localizedName ?? "Mac app", "elements": [],
          "reviewedWindowJpeg": preview.jpeg.base64EncodedString(),
        ])
      guard generation == version else { return }
      let proposal = try JSONDecoder().decode(Proposal.self, from: data)
      if proposal.action.kind == "done" {
        self.preview = nil
        detail = proposal.action.message ?? "Finished."
        return
      }
      guard proposal.action.kind == "click", let x = proposal.action.x, let y = proposal.action.y,
        (0..<1000).contains(x), (0..<1000).contains(y)
      else { throw ControlError.unsupported }
      marker = CGPoint(x: CGFloat(x) / 1000, y: CGFloat(y) / 1000)
      click = (proposal, preview, app, Date().addingTimeInterval(90))
      review = "Click the marked point in " + (app.localizedName ?? "the selected window") + "."
      detail = ""
    } catch { if version == generation { detail = error.localizedDescription } }
  }
  func suggest() async {
    invalidate()
    let version = generation
    busy = true
    let context = [address, key, String(pid), task].joined(separator: "\n")
    if lastTask != context {
      completed = []
      lastTask = context
    }
    defer { if generation == version { busy = false } }
    do {
      guard let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated else {
        throw ControlError.target
      }
      let tree = try Tree(pid: pid)
      let items = try JSONSerialization.jsonObject(with: JSONEncoder().encode(tree.controls))
      let data = try await request(
        "next",
        [
          "surface": "desktop", "task": task, "app": app.localizedName ?? "Mac app",
          "elements": items, "completed": completed,
        ])
      guard version == generation else { return }
      let proposal = try JSONDecoder().decode(Proposal.self, from: data)
      let action = proposal.action
      if action.kind == "done" {
        detail = action.message ?? "Finished."
        return
      }
      guard let id = action.target, tree.controls.indices.contains(id) else {
        throw ControlError.stale
      }
      let control = tree.controls[id]
      let target = (app.localizedName ?? "App") + " → " + control.role + " " + control.label
      switch action.kind {
      case "press" where control.press: review = "Press " + target
      case "write" where control.write:
        review = "Replace the contents of " + target + " with:\n" + (action.text ?? "")
      default: throw ControlError.unsupported
      }
      pending = (proposal, tree, app)
      detail = ""
    } catch { if version == generation { detail = error.localizedDescription } }
  }
  func apply() async {
    if let (proposal, frame, app, expiry) = click, let x = proposal.action.x,
      let y = proposal.action.y
    {
      invalidate()
      let version = generation
      busy = true
      defer { if generation == version { busy = false } }
      do {
        guard Date() < expiry else { throw WindowFailure.changed }
        guard AXIsProcessTrusted() else { throw WindowFailure.input }
        _ = try await request("apply", ["id": proposal.id])
        try await frame.applyClick(
          x: x, y: y, app: app, isCurrent: { self.generation == version && Date() < expiry })
        detail = "Click applied. Preview the window again to continue."
      } catch { if generation == version { detail = error.localizedDescription } }
      return
    }
    guard let (proposal, tree, app) = pending, let id = proposal.action.target else { return }
    invalidate()
    let version = generation
    busy = true
    defer { if generation == version { busy = false } }
    do {
      _ = try await request("apply", ["id": proposal.id])
      guard generation == version else { return }
      guard !app.isTerminated, app.processIdentifier == pid, AXIsProcessTrusted() else {
        throw ControlError.stale
      }
      let current = try Tree(pid: pid)
      guard CFEqual(tree.window, current.window), current.controls.indices.contains(id),
        current.controls[id] == tree.controls[id], CFEqual(tree.nodes[id], current.nodes[id])
      else { throw ControlError.stale }
      let node = current.nodes[id]
      let status =
        proposal.action.kind == "press"
        ? AXUIElementPerformAction(node, kAXPressAction as CFString)
        : AXUIElementSetAttributeValue(
          node, kAXValueAttribute as CFString, (proposal.action.text ?? "") as CFString)
      guard status == .success else { throw ControlError.unsupported }
      completed = Array(
        (completed + [proposal.action.kind + " " + current.controls[id].label]).suffix(8))
      detail = "Action completed. Request another step to continue."
    } catch { if version == generation { detail = error.localizedDescription } }
  }
}
private struct Panel: View {
  @StateObject private var c = Controller()
  var body: some View {
    Form {
      Section("Self-hosted workspace") {
        TextField("Workspace address", text: $c.address)
        SecureField("Pairing key", text: $c.key)
        Text("Get a 15-minute desktop key from Agent Computer in your workspace.")
      }
      Section("Mac app") {
        Picker("Target", selection: $c.pid) {
          Text("Choose an app").tag(pid_t(0))
          ForEach(c.apps, id: \.processIdentifier) { app in
            Text(app.localizedName ?? "App").tag(app.processIdentifier)
          }
        }
        HStack {
          Button("Refresh apps") { c.refresh() }
          Button("Enable Accessibility") { c.permissions() }
        }
      }
      Section("Task") {
        TextField("What should the agent do?", text: $c.task)
        Text(
          "Requesting a step sends control labels from the selected app to your workspace AI provider."
        )
        HStack {
          Button("Pick up chat task") { Task { await c.handoff(finish: false) } }.disabled(
            c.key.isEmpty || c.busy)
          if c.handoffRun != nil {
            Button("Mark task finished") { Task { await c.handoff(finish: true) } }.disabled(c.busy)
          }
        }
        Button("Request next step") { Task { await c.suggest() } }.disabled(
          c.busy || c.pid == 0 || c.key.isEmpty || c.task.isEmpty)
      }
      Section("Window preview") {
        Button("List windows") { Task { await c.listWindows() } }.disabled(c.busy || c.pid == 0)
        if !c.choices.isEmpty {
          Picker("Window", selection: $c.windowID) {
            Text("Choose a window").tag(CGWindowID(0))
            ForEach(c.choices) { w in Text(w.title).tag(w.id) }
          }
          Button("Preview locally") { Task { await c.capturePreview() } }.disabled(
            c.busy || c.windowID == 0)
        }
        if let preview = c.preview {
          Image(decorative: preview.pixels, scale: 1).resizable().aspectRatio(contentMode: .fit)
            .overlay {
              GeometryReader { g in
                if let pt = c.marker {
                  Circle().stroke(.white, lineWidth: 6).overlay(Circle().stroke(.red, lineWidth: 3))
                    .frame(width: 18, height: 18).position(
                      x: g.size.width * pt.x, y: g.size.height * pt.y)
                }
              }
            }
          Text(
            "Share this image with the AI provider configured at " + c.address
              + " to request one proposed click.")
          HStack {
            Button("Share preview and request click") { Task { await c.sharePreview() } }.disabled(
              c.busy || c.task.isEmpty || c.key.isEmpty || c.marker != nil)
            Button("Clear preview") { c.invalidate() }
          }
        }
      }
      if !c.review.isEmpty {
        Section("Proposed action") {
          Text(c.review).textSelection(.enabled)
          HStack {
            Button(c.marker == nil ? "Apply action" : "Apply marked click") {
              Task { await c.apply() }
            }
            Button("Discard") { c.invalidate() }
          }
        }
      }
      if !c.detail.isEmpty { Text(c.detail).textSelection(.enabled) }
      Button("Disconnect") { c.disconnect() }
    }.formStyle(.grouped).frame(minWidth: 510, minHeight: 520).onAppear {
      c.refresh()
      if !AXIsProcessTrusted() { c.detail = "Enable Accessibility to control a selected Mac app." }
    }.onDisappear { c.disconnect() }.onOpenURL { _ in NSApp.activate(ignoringOtherApps: true) }
  }
}
@main struct SATComputer: App {
  var body: some Scene { Window("SAT Agent Computer", id: "main") { Panel() } }
}
