import Foundation
import os

enum SATLog {
    private static let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "com.smartaiteam.app", category: "SAT")

    static func debug(_ message: String) {
        #if DEBUG
        logger.debug("\(message, privacy: .private)")
        #endif
    }

    static func error(_ message: String) {
        logger.error("\(message, privacy: .private)")
    }
}
