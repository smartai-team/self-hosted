import Foundation

/// Chat model ids and labels for the iOS pickers.
/// Characteristic ids match `chatModelAutoPickerModels()` in `lib/chatModelAutoRouter.ts`.
enum SATChatModels {
    /// Workspace routing sentinel. The server keeps a real OpenClaw primary and sets `modelRouting` to auto.
    static let workspaceAutoToken = "__auto__"
    /// Agent override sentinel. Saved as “no override” so the agent follows workspace routing.
    static let systemDefaultToken = "__system_default__"
    static let autoTitle = "Auto"
    static let autoSubtitle = "Starts on Luna and escalates only when the task needs it."

    /// Always offered, even when the live Codex catalog is only Sol.
    static var characteristicModelIDs: [String] { SATSupportedModelCatalog.bundled.featuredModelIds }


    static func pickerModelIDs(catalog: [String], extras: [String] = []) -> [String] {
        var seen = Set<String>()
        var ordered: [String] = []

        func add(_ raw: String) {
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = id.lowercased()
            guard !id.isEmpty else { return }
            guard key != workspaceAutoToken, key != systemDefaultToken, key != "auto" else { return }
            guard seen.insert(key).inserted else { return }
            ordered.append(id)
        }

        for id in characteristicModelIDs {
            add(id)
        }
        let rest = (SATSupportedModelCatalog.bundled.models + catalog + extras).sorted {
            displayTitle(for: $0).localizedCaseInsensitiveCompare(displayTitle(for: $1)) == .orderedAscending
        }
        for id in rest {
            add(id)
        }
        return ordered
    }

    static func displayTitle(for modelID: String) -> String {
        switch modelID.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
        case "openai/gpt-6-luna": return "GPT 6 Luna"
        case "openai/gpt-6-sol": return "GPT 6 Sol"
        case "openai/gpt-6-astra": return "GPT 6 Astra"
        case "openai/gpt-6.1-terra": return "GPT 6.1 Terra"
        case "openai/gpt-6.1-sol": return "GPT 6.1 Sol"
        case "openai/gpt-6.2-sol": return "GPT 6.2 Sol"
        case "openai/gpt-6.2-astra": return "GPT 6.2 Astra"
        case "openai/gpt-5.6-luna": return "GPT 5.6 Luna"
        case "openai/gpt-5.6-terra": return "GPT 5.6 Terra"
        case "openai/gpt-5.6-sol": return "GPT 5.6 Sol"
        case "google/gemini-3.1-pro-preview": return "Gemini 3.1 Pro"
        case "google/gemini-4-hydrogen": return "Gemini 4 Hydrogen"
        case "google/gemini-4-neon": return "Gemini 4 Neon"
        case "google/gemini-4-argon": return "Gemini 4 Argon"
        case "google/gemini-4-carbon": return "Gemini 4 Carbon"
        case "google/gemini-3-flash-preview": return "Gemini 3 Flash"
        case "anthropic/claude-sonnet-5": return "Claude Sonnet 5"
        case "anthropic/claude-opus-5": return "Claude Opus 5"
        case "anthropic/claude-fable-5": return "Claude Fable 5"
        case "anthropic/claude-sonnet-5-5": return "Claude Sonnet 5.5"
        case "anthropic/claude-opus-5-5": return "Claude Opus 5.5"
        case "anthropic/claude-fable-5-2": return "Claude Fable 5.2"
        case "moonshot/kimi-k3": return "Kimi K3"
        case "moonshot/kimi-k2.7-code": return "Kimi K2.7 Code"
        case "moonshot/kimi-k2.6": return "Kimi K2.6"
        case "xai/grok-4.7": return "Grok 4.7"
        case "xai/grok-4.6": return "Grok 4.6"
        case "xai/grok-4.5": return "Grok 4.5"
        case "xai/grok-4.3": return "Grok 4.3"
        case "xai/grok-4.20": return "Grok 4.20"
        default:
            let tail = modelID.split(separator: "/").last.map(String.init) ?? modelID
            return tail.isEmpty ? modelID : tail
        }
    }

    static func menuItems(modelIDs: [String], leading: [SATPopupMenuItem] = []) -> [SATPopupMenuItem] {
        leading + modelIDs.map { id in
            SATPopupMenuItem(id: id, title: displayTitle(for: id))
        }
    }

    static var agentAutoItem: SATPopupMenuItem {
        SATPopupMenuItem(
            id: systemDefaultToken,
            title: autoTitle,
            subtitle: autoSubtitle,
            systemImage: "sparkles"
        )
    }

    static var workspaceAutoItem: SATPopupMenuItem {
        SATPopupMenuItem(
            id: workspaceAutoToken,
            title: autoTitle,
            subtitle: autoSubtitle,
            systemImage: "sparkles"
        )
    }

    static func prefersWorkspaceAuto(modelRouting: String?) -> Bool {
        let raw = modelRouting?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
        if raw == "manual" || raw == "fixed" || raw == "off" { return false }
        return true
    }
}
