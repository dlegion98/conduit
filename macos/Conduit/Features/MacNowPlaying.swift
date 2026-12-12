import Foundation

/// What's playing in Music or Spotify on this Mac, for the phone's Remote tab.
///
/// Both apps announce every play/pause/track change with a distributed notification, so nothing
/// here polls. The phone gets updates only while its media panel is on screen (`mac-media-watch`),
/// so a phone in a pocket is never woken by a track change.
final class MacNowPlaying: NSObject {
    static let shared = MacNowPlaying()

    private static let sources = [
        "com.apple.Music.playerInfo": "Music",
        "com.spotify.client.PlaybackStateChanged": "Spotify",
    ]

    /// The last state either app announced (`active: false` until something plays).
    private(set) var current: [String: Any] = ["active": false]
    private var watching = false
    private var lastSent: NSDictionary?
    private var pending: DispatchWorkItem?

    func start() {
        let center = DistributedNotificationCenter.default()
        for name in Self.sources.keys {
            // A menu bar app is almost never the active app, and distributed notifications are held back
            // for inactive apps unless they ask for immediate delivery.
            center.addObserver(self, selector: #selector(playerChanged(_:)), name: Notification.Name(name),
                               object: nil, suspensionBehavior: .deliverImmediately)
        }
    }

    @objc private func playerChanged(_ note: Notification) {
        guard let app = Self.sources[note.name.rawValue] else { return }
        let info = note.userInfo ?? [:]
        DispatchQueue.main.async { self.update(app: app, info: info) }
    }

    private func update(app: String, info: [AnyHashable: Any]) {
        let state = info["Player State"] as? String ?? ""
        let showingOther = current.bool("active") && current.str("app") != app
        // Pausing or quitting one app shouldn't hide a song that's playing in the other.
        if state != "Playing" && showingOther && current.bool("playing") { return }
        if state == "Stopped" || state.isEmpty {
            current = ["active": false, "app": app]
        } else {
            let duration = (info["Total Time"] as? NSNumber) ?? (info["Duration"] as? NSNumber)
            current = [
                "active": true,
                "app": app,
                "title": info["Name"] as? String ?? "",
                "artist": info["Artist"] as? String ?? "",
                "album": info["Album"] as? String ?? "",
                "playing": state == "Playing",
                "durationMs": duration?.int64Value ?? 0,
            ]
        }
        scheduleSend()
    }

    /// Called when the phone shows or hides its media panel. Showing it sends the current state at once.
    func setWatching(_ on: Bool) {
        watching = on
        pending?.cancel()
        pending = nil
        guard on else { return }
        lastSent = nil
        sendIfChanged()
    }

    /// Track changes often arrive as a burst (stop, then play); send one update for the lot.
    private func scheduleSend() {
        guard watching else { return }
        pending?.cancel()
        let work = DispatchWorkItem { [weak self] in self?.sendIfChanged() }
        pending = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: work)
    }

    private func sendIfChanged() {
        guard watching else { return }
        let snapshot = NSDictionary(dictionary: current)
        if let lastSent, lastSent.isEqual(snapshot) { return }
        lastSent = snapshot
        AppModel.shared.send("mac-media", current)
    }
}
