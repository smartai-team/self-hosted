import Foundation

#if targetEnvironment(macCatalyst) || os(macOS)
enum SATMacPermission: String, CaseIterable {
    case accessibility = "Accessibility"
    case screen = "Screen Recording"
    case automation = "Automation"

    var explanation: String {
        switch self {
        case .accessibility: "Allow Smart AI Teams to click or scroll in the target app."
        case .screen: "Allow Smart AI Teams to read the selected window."
        case .automation: "Allow Smart AI Teams to ask the selected app to read or create a draft."
        }
    }

    static func blocking(_ message: String) -> Self? {
        switch message {
        case "Enable Accessibility for Smart AI Teams before applying a click.": .accessibility
        case "Allow Screen Recording for Smart AI Teams in macOS Privacy & Security, then reopen Smart AI Teams if requested.": .screen
        case "Allow Smart AI Teams to control the selected app in System Settings → Privacy & Security → Automation.": .automation
        default: nil
        }
    }
}

@MainActor @objc(SATDesktopBridge) protocol SATDesktopBridge: NSObjectProtocol {
    init()
    func openTaskApplication(_ name: String, reply: @escaping (Int32, String?) -> Void)
    func listWindows(_ reply: @escaping ([NSDictionary], String?) -> Void)
    func preview(_ pid: Int32, window: UInt32, reply: @escaping (Data?, String?) -> Void)
    func openPrivacySettings(_ permission: String) -> Bool
    func apply(_ x: Int, y: Int, authorized: @escaping () -> Bool, reply: @escaping (String?) -> Void)
    func readMail(_ pid: Int32, window: UInt32, reply: @escaping (String?, String?) -> Void)
    func draftMail(_ pid: Int32, window: UInt32, body: String, authorized: @escaping () -> Bool,
                   reply: @escaping (String?) -> Void)
    func showStopControl(_ stop: @escaping () -> Void)
    func hideStopControl()
    func fillEmptyDocument(_ text: String, authorized: @escaping () -> Bool, reply: @escaping (String?) -> Void)
    func navigationLabels() -> [String]
    func navigate(_ label: String, authorized: @escaping () -> Bool, reply: @escaping (String?) -> Void)
    func scroll(_ direction: Int, authorized: @escaping () -> Bool, reply: @escaping (String?) -> Void)
    func invalidate()
}
#endif
