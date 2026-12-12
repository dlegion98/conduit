import AppKit
import Foundation

/// Optionally keeps Notifications → History across restarts of Conduit.
///
/// Off by default, because it writes notification text (including message previews) to disk. The file
/// lives in ~/Library/Application Support/Conduit and only your user account can read it. Turning the
/// setting off deletes it.
enum NotificationHistoryStore {
    static let settingKey = "keepNotificationHistory"
    static var enabled: Bool { UserDefaults.standard.bool(forKey: settingKey) }

    private struct Entry: Codable {
        let key, pkg, app, title, text: String
        let time: Double
    }

    private struct File: Codable {
        var entries: [Entry]
        /// One icon per app (base64 PNG), so the list looks the same after a restart.
        var icons: [String: String]
    }

    private static let queue = DispatchQueue(label: "dev.conduit.notification-history", qos: .utility)
    /// Encoded app icons, so each icon is turned into PNG once per launch rather than on every save.
    private static var encodedIcons: [String: String] = [:]

    private static var url: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Application Support")
        return base.appendingPathComponent("Conduit", isDirectory: true).appendingPathComponent("notification-history.json")
    }

    /// The saved history, newest first (empty when the setting is off or nothing was saved).
    static func load() -> [PhoneNotification] {
        guard enabled, let data = try? Data(contentsOf: url), let file = try? JSONDecoder().decode(File.self, from: data) else { return [] }
        encodedIcons = file.icons
        let icons = file.icons.compactMapValues { NSImage.fromBase64($0) }
        return file.entries.map {
            PhoneNotification(id: $0.key, pkg: $0.pkg, app: $0.app, title: $0.title, text: $0.text,
                              time: Date(timeIntervalSince1970: $0.time), actions: [], icon: icons[$0.pkg])
        }
    }

    /// Writes the history in the background (or right away when Conduit is quitting).
    static func save(_ list: [PhoneNotification], now: Bool = false) {
        guard enabled else { return }
        for n in list where encodedIcons[n.pkg] == nil {
            if let png = n.icon?.pngData() { encodedIcons[n.pkg] = png.base64EncodedString() }
        }
        let pkgs = Set(list.map(\.pkg))
        let file = File(
            entries: list.map { Entry(key: $0.id, pkg: $0.pkg, app: $0.app, title: $0.title, text: $0.text, time: $0.time.timeIntervalSince1970) },
            icons: encodedIcons.filter { pkgs.contains($0.key) }
        )
        let write = {
            guard let data = try? JSONEncoder().encode(file) else { return }
            let target = url
            try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
            do {
                try data.write(to: target, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: target.path)
            } catch {
                NSLog("Conduit: couldn't save notification history: \(error.localizedDescription)")
            }
        }
        if now { queue.sync(execute: write) } else { queue.async(execute: write) }
    }

    /// Deletes the saved file (when the setting is turned off).
    static func erase() {
        queue.async { try? FileManager.default.removeItem(at: url) }
    }
}
