#if targetEnvironment(macCatalyst)
import Foundation

@MainActor enum MacWindowDiscovery {
    enum Match {
        case ready(MacTaskWindow)
        case choose([MacTaskWindow])
        case consult([MacTaskWindow])
        case open(String)
    }

    // Only these named system apps may be launched by discovery. Running third-party apps are also searchable.
    static let launchable = ["Mail", "TextEdit", "Preview", "Safari", "Calendar", "Notes", "Reminders", "Finder", "Calculator"]
    private static let ignored = Set("a an and are at by check choose current do document find for from in is it mac me my of on open page please read review scroll selected show summarize tab that the then this to use using what window with write".split(separator: " ").map(String.init))

    private static func words(_ s: String) -> [String] {
        s.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
            .lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
    }

    private static func phrase(_ name: String, in sentence: String) -> Bool {
        let terms = words(name).joined(separator: " ")
        return !terms.isEmpty && sentence.contains(" " + terms + " ")
    }

    private static func aliases(for name: String) -> [String] {
        switch name.lowercased() {
        case "google chrome": return [name, "Chrome"]
        case "microsoft outlook": return [name, "Outlook"]
        case "microsoft word": return [name, "Word"]
        case "microsoft excel": return [name, "Excel"]
        case "visual studio code", "code": return [name, "VS Code", "Visual Studio Code"]
        case "mail": return [name, "Apple Mail"]
        default: return [name]
        }
    }

    private static func titled(_ windows: [MacTaskWindow], task: String) -> [MacTaskWindow] {
        let terms = Set(words(task)).subtracting(ignored)
        let scores = windows.map { w -> (MacTaskWindow, Int) in
            let title = Set(words(w.title)).subtracting(words(w.app)).subtracting(ignored)
            guard !title.isEmpty, !w.title.hasPrefix("Window ") else { return (w, 0) }
            let exact = phrase(w.title, in: " " + words(task).joined(separator: " ") + " ")
            let overlaps = title.intersection(terms).filter { $0.count >= 3 }
            return (w, exact ? 1000 + title.count : (overlaps.count >= 2 ? overlaps.count : 0))
        }
        guard let top = scores.map(\.1).max(), top > 0 else { return [] }
        return scores.filter { $0.1 == top }.map(\.0)
    }

    static func within(_ windows: [MacTaskWindow], task: String) -> Match {
        let matches = titled(windows, task: task)
        let candidates = matches.isEmpty ? windows : matches
        if candidates.count == 1 { return .ready(candidates[0]) }
        if refersToCurrent(task), let first = candidates.compactMap(\.frontRank).min(),
           let front = candidates.first(where: { $0.frontRank == first }) { return .ready(front) }
        return .choose(candidates)
    }

    private static func refersToCurrent(_ task: String) -> Bool {
        let sentence = " " + words(task).joined(separator: " ") + " "
        return ["current window", "frontmost window", "this window", "active window", "current tab", "this tab",
                "this document", "current document", "on screen", "on my screen"].contains { phrase($0, in: sentence) }
    }

    static func match(task: String, windows: [MacTaskWindow]) -> Match {
        let sentence = " " + words(task).joined(separator: " ") + " "
        let names = Set(windows.map(\.app)).union(launchable)
        let explicit = names.filter { name in aliases(for: name).contains { alias in
            ["in", "using", "with", "open", "launch"].contains { phrase($0 + " " + alias, in: sentence) }
        }}
        let mentioned = names.filter { name in aliases(for: name).contains { phrase($0, in: sentence) } }
        let selected = explicit.isEmpty ? mentioned : explicit
        if selected.count == 1, let app = selected.first {
            let matches = windows.filter { $0.app == app }
            return matches.isEmpty ? .open(app) : within(matches, task: task)
        }
        if selected.count > 1 { return .choose(windows.filter { selected.contains($0.app) }) }
        let titles = titled(windows, task: task)
        if !titles.isEmpty { return within(titles, task: task) }
        if refersToCurrent(task) { return within(windows, task: task) }

        let mailTask = ["email", "inbox", "e mail"].contains { phrase($0, in: sentence) }
        if mailTask {
            let mail = windows.filter {
                $0.mail || ["Microsoft Outlook", "Outlook", "Thunderbird", "Mimestream"].contains($0.app) ||
                words($0.title).contains("gmail")
            }
            if !mail.isEmpty { return within(mail, task: task) }
        }
        return .consult(windows)
    }

    static func inventory(bridge: SATDesktopBridge) async throws -> [MacTaskWindow] {
        try await withCheckedThrowingContinuation { c in
            bridge.listWindows { rows, error in
                if let error { c.resume(throwing: MacComputerError(error)); return }
                c.resume(returning: rows.compactMap { row in
                    guard let pid = row["pid"] as? Int32, let id = row["id"] as? UInt32,
                          let title = row["title"] as? String, let app = row["app"] as? String else { return nil }
                    return MacTaskWindow(pid: pid, id: id, title: title, app: app, mail: row["mail"] as? Bool == true,
                                         textEdit: row["textEdit"] as? Bool == true, frontRank: row["rank"] as? Int)
                })
            }
        }
    }

    static func discover(task: String, bridge: SATDesktopBridge, planner: MacTaskPlanner,
                         current: @escaping @MainActor () -> Bool) async throws -> Match {
        func check() throws {
            guard current(), !Task.isCancelled else { throw CancellationError() }
        }
        try check()
        var rows = try await inventory(bridge: bridge)
        try check()
        switch match(task: task, windows: rows) {
        case .open(let name):
            let pid: Int32 = try await withCheckedThrowingContinuation { c in
                bridge.openTaskApplication(name) { pid, error in
                    if pid > 0 { c.resume(returning: pid) }
                    else { c.resume(throwing: MacComputerError(error ?? "Couldn’t open " + name + ".")) }
                }
            }
            for attempt in 0..<10 {
                try check()
                rows = try await inventory(bridge: bridge)
                try check()
                let matches = rows.filter { $0.pid == pid }
                if !matches.isEmpty { return within(matches, task: task) }
                if attempt < 9 { try await Task.sleep(for: .milliseconds(300)) }
            }
            throw MacComputerError(name + " has no visible window for this task.")
        case .consult:
            let apps = Set(rows.map(\.app)).sorted()
            guard !apps.isEmpty, apps.count <= 120 else { return .choose(rows) }
            let choices = apps.enumerated().map { MacTaskElement(id: $0.offset, role: "open application", label: $0.element, press: true, write: false) }
            let instruction = "Identify the open application for this task. Choose press on an app only if the task indicates it. If unclear or unavailable, choose done. Task: " + task
            guard instruction.utf16.count <= 1500 else { return .choose(rows) }
            do {
                let plan = try await planner(instruction, "Choose app for Mac task", choices, [])
                try check()
                guard plan.action.kind == "press", let i = plan.action.target, apps.indices.contains(i) else { return .choose(rows) }
                try await plan.approve()
                try check()
                let fresh = try await inventory(bridge: bridge)
                try check()
                return within(fresh.filter { $0.app == apps[i] }, task: task)
            } catch is CancellationError { throw CancellationError() }
            catch { try check(); return .choose(rows) }
        case let result: return result
        }
    }
}
#endif
