import Foundation

struct ConnectorRegistryResponse: Decodable {
    let ok: Bool
    let connectors: [ConnectorRegistryEntry]?
}

struct ConnectorRegistryEntry: Decodable, Identifiable, Equatable {
    let id: String
    let title: String
    let authKind: String
    let oauthProvider: String?
    let actions: [ConnectorRegistryAction]?
}

struct ConnectorRegistryAction: Decodable, Equatable {
    let id: String
    let title: String
    let risk: String?
}

struct GitOAuthStatusResponse: Decodable {
    let ok: Bool?
    let githubOAuthConfigured: Bool?
    let bitbucketOAuthConfigured: Bool?
}

struct TeamAgentsMdDetailResponse: Decodable {
    let ok: Bool
    let path: String?
    let content: String?
    let sharedPromptManaged: Bool?
    let customOperatingInstructions: String?
    let customOperatingInstructionsUpdatedAt: String?
    let customOperatingInstructionsBackend: String?
    let canEditSharedPrompt: Bool?
    let error: String?
}

struct CustomOperatingInstructionsSaveResponse: Decodable {
    let ok: Bool
    let mirroredToAgents: Int?
    let error: String?
}

struct DriveDocsListResponse: Decodable {
    let ok: Bool
    let docs: [DriveDocItem]?
    let error: String?
}

struct DriveDocItem: Decodable, Identifiable, Equatable {
    let id: String
    let title: String
    let taskId: String?
    let type: String?
    let createdAt: String?
    let updatedAt: String?
}

struct FSListResponse: Decodable {
    let ok: Bool
    let dir: String?
    let entries: [FSEntry]?
    let error: String?
}

struct FSEntry: Decodable, Identifiable, Hashable {
    let name: String
    let path: String
    let kind: String
    let bytes: Int?
    let updatedAt: String?

    var id: String { path }
    var isDirectory: Bool { kind == "dir" }
}

struct FSReadResponse: Decodable {
    let ok: Bool
    let path: String?
    let content: String?
    let bytes: Int?
    let updatedAt: String?
    let canWrite: Bool?
    let error: String?
}

struct MobileConnectorsResponse: Decodable {
    let ok: Bool
    let instanceId: String?
    let connectors: [MobileConnectorItem]?
}

struct MobileConnectorItem: Decodable, Identifiable, Equatable {
    let id: String
    let title: String
    let authKind: String
    let oauthProvider: String?
    let actionCount: Int?
    let oauthCapable: Bool?
    let providerReady: Bool?
    let connected: Bool?
    let mobileConnectSupported: Bool?
    let setupKind: String?
    let setupFields: [MobileConnectorSetupField]?
}

/// Connector ids with native OAuth on iOS (mirrors tenant `CONNECTOR_OAUTH_ROUTES`).
enum SATInAppOAuthConnectors {
    static let ids: Set<String> = [
        "github", "bitbucket", "slack", "jira", "asana", "notion", "webflow",
        "google-ads", "gmail", "google-drive", "gcal", "google-meet",
    ]

    static func contains(_ connectorId: String) -> Bool {
        ids.contains(connectorId.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
    }
}

extension MobileConnectorItem {
    /// True when the app can run ASWebAuthenticationSession OAuth for this connector.
    var supportsInAppOAuth: Bool {
        if oauthCapable == true { return true }
        if setupKind == "oauth" { return true }
        return SATInAppOAuthConnectors.contains(id)
    }

    var supportsInAppManualSetup: Bool {
        let kind = setupKind?.lowercased()
        let serverAllowsMobileSetup = mobileConnectSupported != false
        return serverAllowsMobileSetup && (kind == "api_key" || kind == "manual") && !(setupFields ?? []).isEmpty
    }
}

struct MobileConnectorSetupField: Decodable, Identifiable, Equatable {
    let id: String
    let label: String
    let secretId: String
    let placeholder: String?
    let required: Bool?
    let isSecret: Bool?
}

struct MobileConnectorOAuthStartResponse: Decodable {
    let ok: Bool
    let connectorId: String?
    let provider: String?
    let instanceId: String?
    let authorizeUrl: String?
    let immediate: Bool?
    let callbackScheme: String?
    let error: String?
    let code: String?
}

struct MobileConnectorManualSaveResponse: Decodable {
    let ok: Bool
    let connectorId: String?
    let instanceId: String?
    let written: [String]?
    let error: String?
    let code: String?
    let missingRequired: [String]?
}

struct MobileConnectorTestResponse: Decodable {
    let ok: Bool
    let connectorId: String?
    let instanceId: String?
    let connected: Bool?
    let message: String?
    let details: [String]?
    let missingRequired: [String]?
    let checkedAt: String?
    let error: String?
}

enum SATCapabilityPresentation {
    static func statusLabel(_ raw: String?) -> String {
        switch raw?.lowercased() {
        case "included": "Included"
        case "available": "Available"
        case "requested": "Requested"
        case "provisioning": "Provisioning"
        case "ready": "Ready"
        case "attention": "Needs attention"
        default:
            (raw ?? "unknown").replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    static func statusTone(_ raw: String?) -> SATLabelPill.Tone {
        switch raw?.lowercased() {
        case "ready", "included": .success
        case "attention": .danger
        case "requested", "provisioning": .accent
        default: .neutral
        }
    }

    static func glyph(for id: String) -> String {
        switch id {
        case "apps": "API"
        case "email": "@"
        case "browser": "WWW"
        case "public_web": "LIVE"
        default: String(id.prefix(3)).uppercased()
        }
    }

    static func promise(for id: String) -> String {
        switch id {
        case "apps": "Ship software with SQL + live APIs."
        case "email": "Let departments communicate."
        case "browser": "Research, operate, and verify."
        case "public_web": "Publish on every plan via Artifacts."
        default: "Workspace capability for your agent team."
        }
    }

    static func connectorAuthLabel(_ authKind: String) -> String {
        switch authKind.lowercased() {
        case "oauth": "OAuth"
        case "api-key": "API key"
        case "multi-field": "Credentials"
        case "mcp": "MCP"
        default: authKind.capitalized
        }
    }
}
