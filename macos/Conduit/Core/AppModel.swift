import AppKit
import Combine
import Foundation

struct PhoneNotification: Identifiable, Equatable {
    struct Action: Equatable { let index: Int; let title: String; let reply: Bool }
    let id: String // Android notification key
    let pkg: String
    let app: String
    let title: String
    let text: String
    let time: Date
    let actions: [Action]
    var icon: NSImage?
    /// The sender's picture for message notifications (newer phones), shown on the banner instead of the app icon.
    var photo: NSImage? = nil
}

struct SmsThread: Identifiable, Equatable {
    var id: Int64 { threadId }
    let threadId: Int64
    let address: String
    let name: String
    var snippet: String
    var date: Date
    var read: Bool
    var displayName: String { name.isEmpty ? address : name }
}

struct SmsMessage: Identifiable, Equatable {
    let id: String
    let body: String
    let date: Date
    let outgoing: Bool
    var pending = false
    /// A text sent from the Mac that the phone couldn't send (shown with a Retry button until it's resent).
    var failed = false
    var error = ""
    /// The number a text sent from the Mac went to, so the phone's `sms-sent` can be matched to its bubble.
    var to = ""
    /// The carrier's delivery report: `true` delivered, `false` not delivered, `nil` no report (yet).
    var delivered: Bool? = nil
    /// MMS parts other than text (pictures, videos, contact cards…).
    var attachments: [MmsAttachment] = []
    /// Who sent an incoming message (number and contact name), shown above bubbles in group threads.
    var sender = ""
    var senderName = ""
    var senderLabel: String { senderName.isEmpty ? sender : senderName }

    static func attachments(_ list: [[String: Any]]) -> [MmsAttachment] {
        list.map { MmsAttachment(part: $0.int64("part"), mime: $0.str("mime"), name: $0.str("name")) }
    }
}

/// The last 9 digits of a phone number, so "+44 7700 900123" and "07700900123" compare equal.
func phoneKey(_ address: String) -> String {
    let digits = address.filter(\.isNumber)
    return digits.isEmpty ? address.lowercased() : String(digits.suffix(9))
}

extension Array where Element == SmsMessage {
    /// A group conversation: incoming messages from more than one number (only MMS carry a sender per message).
    var isGroup: Bool {
        Set(filter { !$0.outgoing && !$0.sender.isEmpty }.map { phoneKey($0.sender) }).count > 1
    }
}

struct MmsAttachment: Identifiable, Equatable {
    var id: Int64 { part }
    let part: Int64
    let mime: String
    let name: String
    var isImage: Bool { mime.hasPrefix("image/") }
    var label: String {
        if mime.hasPrefix("video/") { return "Video" }
        if mime.hasPrefix("audio/") { return "Audio" }
        if mime.contains("vcard") { return "Contact card" }
        return name.isEmpty ? "Attachment" : name
    }
}

/// A phone contact matching what's typed in New Message's "To" field.
struct ContactMatch: Identifiable, Equatable {
    var id: String { number }
    let name: String
    let number: String
    let label: String
}

/// One entry in the menu bar's clipboard history (kept in memory only, never written to disk).
struct ClipItem: Identifiable, Equatable {
    let id = UUID()
    let text: String?
    let image: NSImage?
    let fromPhone: Bool
    let date = Date()
}

struct NowPlaying: Equatable {
    var active = false
    var app = ""
    var title = ""
    var artist = ""
    var playing = false
    var positionMs: Int64 = 0
    var durationMs: Int64 = 0
    var art: NSImage?
}

struct CallInfo: Equatable {
    var state = "idle"
    var number = ""
    var name = ""
    var display: String { name.isEmpty ? (number.isEmpty ? "Unknown caller" : number) : name }
}

struct Transfer: Identifiable, Equatable {
    let id: String
    let name: String
    let incoming: Bool
    var progress: Double = 0
    var done = false
    var error: String?
    var url: URL?
}

/// Everything the UI shows. Updated on the main thread.
final class AppModel: ObservableObject {
    static let shared = AppModel()

    @Published var connected = false
    @Published var phoneName = Pairing.shared.pairedPhoneName ?? ""
    @Published var phoneModel = ""
    @Published var battery = -1
    @Published var charging = false
    @Published var paired = Pairing.shared.isPaired
    @Published var pairingURI: String?
    @Published var notifications: [PhoneNotification] = []
    @Published var threads: [SmsThread] = []
    @Published var messages: [Int64: [SmsMessage]] = [:]
    @Published var nowPlaying = NowPlaying()
    @Published var call = CallInfo()
    @Published var transfers: [Transfer] = []
    @Published var ringing = false
    /// The phone is on Do Not Disturb (or a Mode that silences notifications). Newer phones only.
    @Published var phoneDND = false
    @Published var mirroring = false
    @Published var cameraOn = false
    @Published var lastError: String?
    @Published var mutedApps: Set<String> = Set(UserDefaults.standard.stringArray(forKey: "mutedApps") ?? [])
    @Published var seenApps: [String: String] = [:] // pkg -> label
    /// Every notification seen this session, including ones since cleared (newest first, capped).
    @Published var notificationHistory: [PhoneNotification] = [] { didSet { scheduleHistorySave() } }
    private var historySave: DispatchWorkItem?
    @Published var clipboardHistory: [ClipItem] = []
    @Published var contactPhotos: [String: NSImage] = [:] // phone number -> photo
    private var photosRequested: Set<String> = []
    /// MMS pictures fetched this session (part id -> image), loaded when a bubble scrolls into view.
    @Published var mmsImages: [Int64: NSImage] = [:]
    @Published var mmsFailed: Set<Int64> = []
    private var mmsRequested: Set<Int64> = []
    /// The latest answer to a New Message contact search.
    @Published var contactMatches: (query: String, results: [ContactMatch]) = ("", [])
    /// threadId -> date (ms) of the newest message read on the Mac, so a refresh from the phone
    /// (whose read flag only the default SMS app can change) doesn't bring the unread dot back.
    /// Delivery reports matched to a message (phone message id -> delivered?), so a refresh keeps them.
    private var deliveryById: [String: Bool] = [:]
    /// Delivery reports that arrived before their message was listed with its phone id.
    private var awaitingDelivery: [(key: String, body: String, ok: Bool)] = []
    private var readUpTo: [String: Double] = UserDefaults.standard.dictionary(forKey: "smsReadUpTo") as? [String: Double] ?? [:]

    private(set) var control: PeerConnection?
    private var iconCache: [String: NSImage] = [:]
    private var warnedLowBattery = false
    private var lastSeen = Date()
    private var watchdog: Timer?

    func start() {
        LinkServer.shared.onChannel = { [weak self] peer, auth in
            switch peer.channel {
            case .control:
                // Install the handler now (on the connection's queue) so no early message is missed;
                // both hops go through the main queue in order, so attachControl runs first.
                peer.onJSON = { msg in DispatchQueue.main.async { self?.handle(msg) } }
                DispatchQueue.main.async { self?.attachControl(peer, auth: auth) }
            case .mirror: MirrorController.shared.attach(peer)
            case .camera: CameraBridge.shared.attach(peer)
            case .file: FileTransfer.shared.handle(peer)
            }
        }
        LinkServer.shared.start()
        NotificationsBridge.shared.setUp()
        ClipboardSync.shared.start()
        MacStatus.shared.start()
        MacNowPlaying.shared.start()
        loadSavedHistory()
        // The phone sends a keepalive every 90 s (3 min in Battery Saver). The Mac never pings on its own,
        // so the phone's radio isn't woken from this end; it only drops links that have gone quiet.
        watchdog = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            guard let self, let c = self.control else { return }
            if Date().timeIntervalSince(self.lastSeen) > 420 { c.close() }
        }
    }

    // MARK: Pairing

    func beginPairing() {
        control?.close()
        pairingURI = Pairing.shared.beginPairing(port: LinkServer.shared.port)
        paired = false
    }

    func cancelPairing() { pairingURI = nil }

    func unpair() {
        control?.close()
        Pairing.shared.unpair()
        paired = false
        phoneName = ""
    }

    // MARK: Control channel

    private func attachControl(_ peer: PeerConnection, auth: [String: Any]) {
        if let old = control, old !== peer { old.close() }
        control = peer
        lastSeen = Date()
        let name = auth.str("deviceName")
        if !Pairing.shared.isPaired || Pairing.shared.pairedPhoneName != name {
            Pairing.shared.completePairing(phoneName: name.isEmpty ? "Phone" : name)
        }
        phoneName = Pairing.shared.pairedPhoneName ?? name
        paired = true
        pairingURI = nil
        connected = true
        peer.addCloseHandler { [weak self] in
            guard let self, self.control === peer else { return }
            self.control = nil
            self.connected = false
            self.call = CallInfo()
            self.phoneDND = false
            NotificationsBridge.shared.clearCall()
            MacNowPlaying.shared.setWatching(false)
        }
        peer.send(type: "hello", ["deviceName": Pairing.shared.macName])
        MacStatus.shared.sendNow()
        threads = []
        notifications = []
    }

    func send(_ type: String, _ fields: [String: Any] = [:]) {
        control?.send(type: type, fields)
    }

    private func handle(_ msg: [String: Any]) {
        lastSeen = Date()
        switch msg.str("type") {
        case "ping": send("pong")
        case "pong": break
        case "hello":
            phoneName = msg.str("deviceName")
            phoneModel = msg.str("model")
        case "status":
            battery = msg.int("battery")
            charging = msg.bool("charging")
            if battery >= 0 && battery <= 15 && !charging {
                if !warnedLowBattery {
                    warnedLowBattery = true
                    NotificationsBridge.shared.postInfo(title: "\(phoneName) battery low", body: "\(battery)% left — charge it to keep the link going")
                }
            } else if battery > 20 || charging {
                warnedLowBattery = false
            }
        case "notification":
            let n = PhoneNotification(
                id: msg.str("key"), pkg: msg.str("pkg"), app: msg.str("app"),
                title: msg.str("title"), text: msg.str("text"),
                time: Date(timeIntervalSince1970: msg.double("time") / 1000),
                actions: msg.array("actions").map { .init(index: $0.int("index"), title: $0.str("title"), reply: $0.bool("reply")) },
                icon: NSImage.fromBase64(msg.str("icon")) ?? iconCache[msg.str("pkg")],
                photo: NSImage.fromBase64(msg.str("photo"))
            )
            if let icon = n.icon { iconCache[n.pkg] = icon } // the phone sends each app's icon once
            seenApps[n.pkg] = n.app
            // After a reconnect the phone re-sends everything still in its shade; don't banner those again.
            let alreadyShown = notificationHistory.contains { $0.id == n.id && $0.title == n.title && $0.text == n.text }
            notifications.removeAll { $0.id == n.id }
            notifications.insert(n, at: 0)
            if notifications.count > 200 { notifications.removeLast(notifications.count - 200) }
            notificationHistory.removeAll { $0.id == n.id }
            notificationHistory.insert(n, at: 0)
            if notificationHistory.count > 500 { notificationHistory.removeLast(notificationHistory.count - 500) }
            if !mutedApps.contains(n.pkg) && !alreadyShown { NotificationsBridge.shared.post(n, quiet: quietForPhoneDND) }
        case "notification-removed":
            let key = msg.str("key")
            notifications.removeAll { $0.id == key }
            NotificationsBridge.shared.remove(key: key)
        case "clipboard":
            ClipboardSync.shared.applyRemote(msg)
        case "sms-threads":
            let marks = readUpTo
            threads = msg.array("threads").map { (t: [String: Any]) -> SmsThread in
                let tid = t.int64("threadId"), date = t.double("date")
                let readHere = (marks[String(tid)] ?? 0) >= date
                return SmsThread(threadId: tid, address: t.str("address"), name: t.str("name"),
                                 snippet: t.str("snippet"), date: Date(timeIntervalSince1970: date / 1000), read: t.bool("read") || readHere)
            }
            requestContactPhotos()
        case "contact-photos":
            for p in msg.array("photos") {
                let address = p.str("address")
                if let image = NSImage.fromBase64(p.str("photo")) { contactPhotos[address] = image }
            }
        case "sms-messages":
            let tid = msg.int64("threadId")
            // Texts from the Mac that are still on their way, or that failed, aren't on the phone yet: keep them.
            let local = (messages[tid] ?? []).filter { $0.pending || $0.failed }
            let fetched = msg.array("messages").map { (m: [String: Any]) -> SmsMessage in
                let id = String(m.int64("id"))
                var message = SmsMessage(id: id, body: m.str("body"),
                                         date: Date(timeIntervalSince1970: m.double("date") / 1000), outgoing: m.bool("outgoing"),
                                         attachments: SmsMessage.attachments(m.array("attachments")),
                                         sender: m.bool("outgoing") ? "" : m.str("address"), senderName: m.str("name"))
                // `delivered` comes from the phone's SMS database (newer phones); a report seen this session also counts.
                if m.bool("delivered") { message.delivered = true } else if let ok = deliveryById[id] { message.delivered = ok }
                return message
            }
            messages[tid] = local.isEmpty ? fetched : (fetched + local).sorted { $0.date < $1.date }
            if !awaitingDelivery.isEmpty {
                let waiting = awaitingDelivery
                awaitingDelivery = waiting.filter { !applyDelivery(key: $0.key, body: $0.body, ok: $0.ok) }
            }
        case "mms-image":
            let part = msg.int64("part")
            if let image = NSImage.fromBase64(msg.str("image")) { mmsImages[part] = image } else { mmsFailed.insert(part) }
        case "contacts":
            contactMatches = (msg.str("query"), msg.array("results").map {
                ContactMatch(name: $0.str("name"), number: $0.str("number"), label: $0.str("label"))
            })
        case "sms-received":
            let tid = msg.int64("threadId")
            let date = Date(timeIntervalSince1970: msg.double("date") / 1000)
            // Picture messages (`mms: true`) carry their id, attachments and a ready-made preview ("📷 Photo").
            let snippet = msg.str("snippet").isEmpty ? msg.str("body") : msg.str("snippet")
            let id = msg.int64("id")
            if let i = threads.firstIndex(where: { $0.threadId == tid }) {
                threads[i].snippet = snippet; threads[i].date = date; threads[i].read = false
                let t = threads.remove(at: i); threads.insert(t, at: 0)
            } else {
                threads.insert(SmsThread(threadId: tid, address: msg.str("address"), name: msg.str("name"),
                                         snippet: snippet, date: date, read: false), at: 0)
                requestContactPhotos()
            }
            if let list = messages[tid], id == 0 || !list.contains(where: { $0.id == String(id) }) {
                let m = SmsMessage(id: id == 0 ? UUID().uuidString : String(id), body: msg.str("body"), date: date, outgoing: false,
                                   attachments: SmsMessage.attachments(msg.array("attachments")),
                                   sender: msg.str("address"), senderName: msg.str("name"))
                messages[tid] = list + [m]
            }
        case "sms-sent":
            // The phone may write the number differently from how it was typed ("07700…" vs "+447700…").
            let key = phoneKey(msg.str("address"))
            let tid = messages.first(where: { entry in entry.value.contains { m in m.pending && phoneKey(m.to) == key } })?.key
                ?? threads.first(where: { phoneKey($0.address) == key })?.threadId
            let ok = msg.bool("ok")
            if let tid, var list = messages[tid] {
                if let i = list.firstIndex(where: { $0.pending && phoneKey($0.to) == key }) {
                    list[i].pending = false
                    if !ok { list[i].failed = true; list[i].error = msg.str("error").isEmpty ? "Not sent" : msg.str("error") }
                } else if ok, let i = list.firstIndex(where: { $0.failed && $0.error == Self.noAnswer && phoneKey($0.to) == key }) {
                    // It went after all, just later than we waited: the refresh below shows the real message.
                    list.remove(at: i)
                }
                messages[tid] = list
            }
            if !ok {
                lastError = msg.str("error").isEmpty ? "Message not sent" : msg.str("error")
                break
            }
            send("sms-list-threads")
            if let tid { send("sms-list-messages", ["threadId": tid]) }
        case "sms-delivered":
            // The carrier's report for a text sent from the Mac (newer phones only).
            let key = phoneKey(msg.str("address")), body = msg.str("body"), ok = msg.bool("ok")
            if !applyDelivery(key: key, body: body, ok: ok) {
                awaitingDelivery.append((key, body, ok))
                if awaitingDelivery.count > 20 { awaitingDelivery.removeFirst(awaitingDelivery.count - 20) }
                if let tid = threads.first(where: { phoneKey($0.address) == key })?.threadId, messages[tid] != nil {
                    send("sms-list-messages", ["threadId": tid])
                }
            }
            if !ok {
                let who = threads.first(where: { phoneKey($0.address) == key })?.displayName ?? msg.str("address")
                NotificationsBridge.shared.postInfo(title: "Text not delivered", body: "The network couldn't deliver your text to \(who).")
            }
        case "call":
            let previous = call
            call = CallInfo(state: msg.str("state"), number: msg.str("number"), name: msg.str("name"))
            NotificationsBridge.shared.updateCall(call)
            // Rang, then stopped without being answered: a missed call.
            // Declined from the Mac is not a missed call.
            let declinedHere = declinedAt.map { Date().timeIntervalSince($0) < 60 } ?? false
            if call.state != "ringing" { declinedAt = nil }
            if previous.state == "ringing" && call.state == "idle" && !declinedHere {
                let number = previous.number.isEmpty ? call.number : previous.number
                let name = previous.name.isEmpty ? call.name : previous.name
                if msg.bool("outcomeFollows") {
                    // Newer phones check their call log first (declined on the phone or blocked isn't missed).
                    // If the answer doesn't come, show it as missed anyway.
                    let id = UUID()
                    pendingMissed = (number, name, id)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 8) { [weak self] in
                        guard let self, let p = self.pendingMissed, p.id == id else { return }
                        self.pendingMissed = nil
                        NotificationsBridge.shared.missedCall(p.number, name: p.name)
                    }
                } else {
                    NotificationsBridge.shared.missedCall(number, name: name)
                }
            }
        case "call-outcome":
            // How a call that rang out ended, from the phone's call log (newer phones only).
            guard let p = pendingMissed else { break }
            pendingMissed = nil
            if !["declined", "blocked", "answered"].contains(msg.str("outcome")) {
                NotificationsBridge.shared.missedCall(p.number.isEmpty ? msg.str("number") : p.number, name: p.name)
            }
        case "media":
            var np = NowPlaying()
            np.active = msg.bool("active")
            np.app = msg.str("app"); np.title = msg.str("title"); np.artist = msg.str("artist")
            np.playing = msg.bool("playing")
            np.positionMs = msg.int64("positionMs"); np.durationMs = msg.int64("durationMs")
            // Artwork is only sent when the track changes.
            np.art = NSImage.fromBase64(msg.str("art")) ?? (np.title == nowPlaying.title ? nowPlaying.art : nil)
            nowPlaying = np
        case "open-url":
            if let url = URL(string: msg.str("url")), ["http", "https"].contains(url.scheme?.lowercased() ?? "") {
                NSWorkspace.shared.open(url)
            }
        case "mac-input":
            InputInjector.shared.handle(msg)
        case "ring-state":
            ringing = msg.bool("ringing")
        case "ring":
            MacFinder.shared.set(msg.bool("on"))
        case "dnd":
            phoneDND = msg.bool("on")
        case "mac-media-watch":
            MacNowPlaying.shared.setWatching(msg.bool("on"))
        case "error":
            lastError = msg.str("message")
            NotificationsBridge.shared.postInfo(title: "Conduit", body: msg.str("message"))
        default:
            break
        }
    }

    // MARK: Actions used by the UI

    func toggleMute(_ pkg: String) {
        if mutedApps.contains(pkg) { mutedApps.remove(pkg) } else { mutedApps.insert(pkg) }
        UserDefaults.standard.set(Array(mutedApps), forKey: "mutedApps")
    }

    func sendSms(to address: String, body: String, threadId: Int64?) {
        send("sms-send", ["address": address, "body": body])
        guard let tid = threadId else { return }
        let id = UUID().uuidString
        messages[tid, default: []].append(SmsMessage(id: id, body: body, date: Date(), outgoing: true, pending: true, to: address))
        // The phone confirms every send (`sms-sent`). If that never comes (the link dropped), say so
        // instead of leaving a faded bubble that looks like it might still go.
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self, var list = self.messages[tid], let i = list.firstIndex(where: { $0.id == id && $0.pending }) else { return }
            list[i].pending = false
            list[i].failed = true
            list[i].error = Self.noAnswer
            self.messages[tid] = list
        }
    }

    private static let noAnswer = "No answer from the phone"

    /// Marks the newest text to `key` with this body as delivered (or not). Only messages the phone has
    /// listed (with their phone id) are marked, so the mark survives the next refresh.
    @discardableResult
    private func applyDelivery(key: String, body: String, ok: Bool) -> Bool {
        let tids = Set(threads.filter { phoneKey($0.address) == key }.map(\.threadId))
        for (tid, list) in messages where tids.contains(tid) {
            guard let i = list.lastIndex(where: { $0.outgoing && !$0.pending && !$0.failed && $0.body == body && Int64($0.id) != nil })
            else { continue }
            deliveryById[list[i].id] = ok
            if deliveryById.count > 500 { deliveryById.removeAll() }
            messages[tid]?[i].delivered = ok
            return true
        }
        return false
    }

    /// Sends a failed text again from its bubble.
    func retrySms(_ message: SmsMessage, threadId: Int64) {
        messages[threadId]?.removeAll { $0.id == message.id }
        sendSms(to: message.to, body: message.body, threadId: threadId)
    }

    func ring(_ on: Bool) { send("ring", ["on": on]) }

    var unreadThreads: Int { threads.filter { !$0.read }.count }

    /// Marks a thread read here, remembers it across refreshes, and asks the phone to clear
    /// the conversation's notification (and its read flag, where Android allows it).
    func markRead(_ threadId: Int64) {
        guard let i = threads.firstIndex(where: { $0.threadId == threadId }) else { return }
        let wasUnread = !threads[i].read
        threads[i].read = true
        let t = threads[i]
        readUpTo[String(threadId)] = (t.date.timeIntervalSince1970 * 1000).rounded()
        if readUpTo.count > 400 {
            // Keep the most recent marks only.
            let keep = readUpTo.sorted { $0.value > $1.value }.prefix(300)
            readUpTo = Dictionary(uniqueKeysWithValues: keep.map { ($0.key, $0.value) })
        }
        UserDefaults.standard.set(readUpTo, forKey: "smsReadUpTo")
        if wasUnread { send("sms-mark-read", ["threadId": threadId, "address": t.address, "name": t.name]) }
    }

    /// Asks the phone for contact photos it hasn't been asked about yet (once per number per launch).
    private func requestContactPhotos() {
        guard connected else { return }
        let wanted = threads.filter { !$0.name.isEmpty && !photosRequested.contains($0.address) }.map(\.address)
        guard !wanted.isEmpty else { return }
        for batch in stride(from: 0, to: wanted.count, by: 40).map({ Array(wanted[$0..<min($0 + 40, wanted.count)]) }) {
            photosRequested.formUnion(batch)
            send("contact-photos", ["addresses": batch])
        }
    }

    /// Asks the phone for an MMS picture once per session. Older phones don't answer, so give up after a while.
    func loadMmsImage(_ part: Int64) {
        guard connected, mmsImages[part] == nil, !mmsRequested.contains(part) else { return }
        mmsRequested.insert(part)
        mmsFailed.remove(part)
        send("mms-image", ["part": part])
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            guard let self, self.mmsImages[part] == nil else { return }
            self.mmsRequested.remove(part) // allow a retry when the bubble shows again
            self.mmsFailed.insert(part)
        }
    }

    /// Writes an MMS picture to a temporary file (for Preview) or to ~/Downloads/Conduit.
    func exportMmsImage(_ part: Int64, toDownloads: Bool) -> URL? {
        guard let image = mmsImages[part], let tiff = image.tiffRepresentation,
              let jpeg = NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.92]) else { return nil }
        let folder = toDownloads ? FileTransfer.shared.downloadsFolder
            : FileManager.default.temporaryDirectory.appendingPathComponent("Conduit MMS", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var url = folder.appendingPathComponent("MMS \(part).jpg")
        var n = 2
        while toDownloads && FileManager.default.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("MMS \(part) \(n).jpg"); n += 1
        }
        do { try jpeg.write(to: url) } catch { return nil }
        return url
    }

    /// Looks up phone contacts by name or number for New Message (answered with `contacts`).
    func searchContacts(_ query: String) {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard connected, !q.isEmpty else { contactMatches = ("", []); return }
        send("contacts-search", ["query": q])
    }

    // MARK: Notification history on disk (opt-in)

    private func loadSavedHistory() {
        let saved = NotificationHistoryStore.load()
        guard !saved.isEmpty else { return }
        for n in saved {
            if let icon = n.icon, iconCache[n.pkg] == nil { iconCache[n.pkg] = icon }
            if seenApps[n.pkg] == nil { seenApps[n.pkg] = n.app }
        }
        notificationHistory = saved
    }

    /// Saves a few seconds after the last change, so a burst of notifications is one write.
    private func scheduleHistorySave() {
        guard NotificationHistoryStore.enabled else { return }
        historySave?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            NotificationHistoryStore.save(self.notificationHistory)
        }
        historySave = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 3, execute: work)
    }

    /// The Settings switch: on saves the current history now, off deletes the file.
    func setKeepHistory(_ on: Bool) {
        historySave?.cancel()
        if on { NotificationHistoryStore.save(notificationHistory) } else { NotificationHistoryStore.erase() }
    }

    /// On quit: write any pending change before the app goes away.
    func saveHistoryNow() {
        guard historySave != nil else { return }
        historySave?.cancel()
        historySave = nil
        NotificationHistoryStore.save(notificationHistory, now: true)
    }

    // MARK: Clipboard history

    func recordClip(text: String?, image: NSImage?, fromPhone: Bool) {
        guard UserDefaults.standard.object(forKey: "clipboardHistory") as? Bool ?? true else { return }
        if let text {
            guard !text.isEmpty else { return }
            clipboardHistory.removeAll { $0.text == text }
        } else if image == nil {
            return
        }
        clipboardHistory.insert(ClipItem(text: text, image: image, fromPhone: fromPhone), at: 0)
        // At most 20 items, and at most 5 of them images (they can be large).
        var images = 0
        clipboardHistory = clipboardHistory.filter { item in
            if item.image != nil { images += 1; return images <= 5 }
            return true
        }
        if clipboardHistory.count > 20 { clipboardHistory.removeLast(clipboardHistory.count - 20) }
    }

    /// Puts a history item back on the Mac clipboard (clipboard sync then sends it to the phone as usual).
    func copyClip(_ item: ClipItem) {
        let pb = NSPasteboard.general
        pb.clearContents()
        if let text = item.text { pb.setString(text, forType: .string) } else if let image = item.image { pb.writeObjects([image]) }
        ClipboardSync.shared.historyIgnore = pb.changeCount
        if let i = clipboardHistory.firstIndex(of: item) { clipboardHistory.insert(clipboardHistory.remove(at: i), at: 0) }
    }

    func sendClipToPhone(_ item: ClipItem) {
        if let text = item.text {
            send("clipboard", ["text": text])
        } else if let png = item.image?.pngData(), png.count < 8 * 1024 * 1024 {
            send("clipboard", ["image": png.base64EncodedString()])
        }
    }

    func media(_ action: String) { send("media-control", ["action": action]) }

    func answerCall() { send("call-action", ["action": "answer"]) }
    func declineCall() {
        declinedAt = Date()
        send("call-action", ["action": "decline"])
    }

    /// When Decline was pressed on the Mac, so the call ending isn't reported as missed.
    private var declinedAt: Date?
    /// A call that rang out, waiting for the phone's `call-outcome` before "Missed call" is shown.
    private var pendingMissed: (number: String, name: String, id: UUID)?

    /// Phone notifications arrive without a banner or sound while the phone is on Do Not Disturb
    /// (Settings → Notifications → "Follow the phone's Do Not Disturb", on by default).
    var quietForPhoneDND: Bool {
        phoneDND && (UserDefaults.standard.object(forKey: Self.followDNDKey) as? Bool ?? true)
    }
    static let followDNDKey = "followPhoneDND"
    func dial(_ number: String) { send("call-dial", ["number": number]) }
}

extension NSImage {
    static func fromBase64(_ s: String) -> NSImage? {
        guard !s.isEmpty, let data = Data(base64Encoded: s) else { return nil }
        return NSImage(data: data)
    }

    func pngData() -> Data? {
        guard let tiff = tiffRepresentation, let rep = NSBitmapImageRep(data: tiff) else { return nil }
        return rep.representation(using: .png, properties: [:])
    }
}
