import Foundation
import PanellingoKit

/// The App Group shared by the app and the Share Extension. Both targets ship
/// the same entitlement, so a page written by the extension is readable by the
/// app without any IPC.
enum AppGroup {
    static let identifier = "group.com.pedguedes.panellingo"

    static func containerURL() -> URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: identifier)
    }

    /// The handoff queue, or nil when the App Group entitlement is missing
    /// (which only happens in a misconfigured build).
    static var inbox: AppGroupInbox? {
        guard let containerURL = containerURL() else { return nil }
        return AppGroupInbox(rootURL: containerURL)
    }
}
