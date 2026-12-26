import QuickLookThumbnailing
import SwiftUI
import UniformTypeIdentifiers

struct MainView: View {
    enum Section: String, CaseIterable, Identifiable {
        case messages = "Messages", notifications = "Notifications", files = "Files"
        var id: String { rawValue }
        var symbol: String {
            switch self {
            case .messages: return "message"
            case .notifications: return "bell"
            case .files: return "folder"
            }
        }
    }

    @EnvironmentObject var model: AppModel
    @State private var section: Section? = .messages

    var body: some View {
        NavigationSplitView {
            List(Section.allCases, selection: $section) { s in
                Label(s.rawValue, systemImage: s.symbol)
                    .badge(s == .messages ? model.unreadThreads : (s == .notifications ? model.notifications.count : 0))
                    .tag(s)
            }
            .navigationSplitViewColumnWidth(min: 160, ideal: 180)
            .safeAreaInset(edge: .bottom) { phoneCard.padding(10) }
        } detail: {
            switch section ?? .messages {
            case .messages: MessagesView()
            case .notifications: NotificationsView()
            case .files: FilesView()
            }
        }
        .toolbar {
            ToolbarItemGroup {
                Button { MirrorController.shared.start() } label: { Label("Mirror", systemImage: "rectangle.on.rectangle") }
                Button { model.cameraOn ? CameraBridge.shared.stop() : CameraBridge.shared.start() } label: {
                    Label("Webcam", systemImage: model.cameraOn ? "web.camera.fill" : "web.camera")
                }
                Button { model.ring(!model.ringing) } label: { Label("Find Phone", systemImage: "bell.and.waves.left.and.right") }
            }
        }
        .disabled(!model.paired)
        .overlay { if !model.paired { notPaired } }
    }

    private var phoneCard: some View {
        HStack {
            Circle().fill(model.connected ? .green : .orange).frame(width: 8, height: 8)
            Text(model.phoneName.isEmpty ? "Phone" : model.phoneName).font(.callout).lineLimit(1)
            Spacer()
            if model.battery >= 0 { Text("\(model.battery)%").font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
        }
    }

    private var notPaired: some View {
        VStack(spacing: 10) {
            Image(systemName: "iphone.slash").font(.system(size: 44)).foregroundStyle(.secondary)
            Text("No phone paired").font(.title3)
            Text("Choose Pair Phone… from the Conduit menu bar icon.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
    }
}

// MARK: - Messages

struct MessagesView: View {
    @EnvironmentObject var model: AppModel
    @State private var selected: Int64?
    @State private var search = ""
    @State private var composing = false
    /// After sending to someone new, open their conversation as soon as the phone lists it.
    @State private var openWhenReady: String?

    var filtered: [SmsThread] {
        search.isEmpty ? model.threads : model.threads.filter {
            $0.displayName.localizedCaseInsensitiveContains(search) || $0.snippet.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        HSplitView {
            VStack(spacing: 0) {
                HStack {
                    TextField("Search", text: $search).textFieldStyle(.roundedBorder)
                    Button { composing = true; selected = nil } label: { Image(systemName: "square.and.pencil") }
                        .buttonStyle(.borderless).help("New message")
                }
                .padding(8)
                List(filtered, selection: $selected) { t in
                    HStack(alignment: .top, spacing: 9) {
                        ContactAvatar(thread: t, size: 34)
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                if !t.read { Circle().fill(.blue).frame(width: 7, height: 7) }
                                Text(t.displayName).font(.headline).lineLimit(1)
                                Spacer()
                                Text(t.date, format: .relative(presentation: .numeric)).font(.caption2).foregroundStyle(.secondary)
                            }
                            Text(t.snippet).font(.callout).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .padding(.vertical, 3)
                    .tag(t.threadId)
                    .contextMenu {
                        if !t.read { Button("Mark as Read") { model.markRead(t.threadId) } }
                    }
                }
                .overlay {
                    if model.threads.isEmpty {
                        Text(model.connected ? "Loading…" : "Connect your phone to see messages")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .frame(minWidth: 240, idealWidth: 280, maxWidth: 360)

            Group {
                if composing {
                    NewMessageView(cancel: { composing = false }, send: sendNew)
                } else if let id = selected, let thread = model.threads.first(where: { $0.threadId == id }) {
                    ConversationView(thread: thread)
                } else {
                    Text("Select a conversation").foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(minWidth: 360)
        }
        .onAppear { if model.connected { model.send("sms-list-threads") } }
        .onChange(of: model.connected) { _, now in if now { model.send("sms-list-threads") } }
        .onChange(of: model.threads) { _, threads in
            if let key = openWhenReady, let t = threads.first(where: { phoneKey($0.address) == key }) {
                openWhenReady = nil
                selected = t.threadId
            }
        }
        .onChange(of: selected) { _, id in
            if let id { composing = false; model.markRead(id); model.send("sms-list-messages", ["threadId": id]) }
        }
        // A new message in the conversation you're looking at counts as read.
        .onChange(of: model.threads.first(where: { $0.threadId == selected })?.date) { _, _ in
            if let id = selected, NSApp.isActive, model.threads.first(where: { $0.threadId == id })?.read == false { model.markRead(id) }
        }
        .navigationTitle("Messages")
    }

    /// Sends from New Message and shows the conversation, so you can see the text go (or fail).
    private func sendNew(to: String, body: String) {
        let key = phoneKey(to)
        let existing = model.threads.first { phoneKey($0.address) == key }
        model.sendSms(to: to, body: body, threadId: existing?.threadId)
        composing = false
        if let existing { selected = existing.threadId } else { openWhenReady = key }
    }
}

struct ConversationView: View {
    let thread: SmsThread
    @EnvironmentObject var model: AppModel
    @State private var draft = ""

    private var list: [SmsMessage] { model.messages[thread.threadId] ?? [] }
    private var isGroup: Bool { list.isGroup }

    /// In a group, the sender's name goes above the first of each run of their messages.
    private func showsSender(at i: Int) -> Bool {
        let all = list
        guard isGroup, i < all.count else { return false }
        let m = all[i]
        if m.outgoing || m.senderLabel.isEmpty { return false }
        return i == 0 || all[i - 1].outgoing || phoneKey(all[i - 1].sender) != phoneKey(m.sender)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                ContactAvatar(thread: thread, size: 32)
                VStack(alignment: .leading) {
                    Text(thread.displayName).font(.headline)
                    if !thread.name.isEmpty { Text(thread.address).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                Button { model.dial(thread.address) } label: { Label("Call", systemImage: "phone") }
            }
            .padding(12)
            Divider()
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 6) {
                        let lastOutgoing = list.lastIndex(where: { $0.outgoing && !$0.pending && !$0.failed })
                        ForEach(Array(list.enumerated()), id: \.element.id) { i, m in
                            Bubble(message: m, showSender: showsSender(at: i),
                                   showDelivered: i == lastOutgoing,
                                   canRetry: model.connected, retry: { model.retrySms(m, threadId: thread.threadId) }).id(m.id)
                        }
                    }
                    .padding(12)
                }
                .onChange(of: model.messages[thread.threadId]?.count ?? 0) { _, _ in
                    if let last = model.messages[thread.threadId]?.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
                .onAppear {
                    if let last = model.messages[thread.threadId]?.last { proxy.scrollTo(last.id, anchor: .bottom) }
                }
            }
            Divider()
            if isGroup {
                // Sending is SMS to one number; a group reply would silently become a private text.
                Label("Replies from the Mac go to \(thread.displayName) only. Reply to the whole group on your phone.",
                      systemImage: "person.2")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 12).padding(.top, 8)
            }
            HStack {
                TextField(isGroup ? "Text \(thread.displayName) only" : "Text message", text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .lineLimit(1...5)
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up.circle.fill").font(.title2) }
                    .buttonStyle(.borderless)
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !model.connected)
            }
            .padding(10)
        }
    }

    private func send() {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        model.sendSms(to: thread.address, body: text, threadId: thread.threadId)
        draft = ""
    }
}

/// The contact's photo from the phone, or their initials (a person glyph for bare numbers).
struct ContactAvatar: View {
    let thread: SmsThread
    let size: CGFloat
    @EnvironmentObject var model: AppModel

    private var initials: String {
        let words = thread.name.split(separator: " ").filter { $0.first?.isLetter == true }
        return String(words.prefix(2).compactMap(\.first)).uppercased()
    }

    var body: some View {
        Group {
            if let photo = model.contactPhotos[thread.address] {
                Image(nsImage: photo).resizable().scaledToFill()
            } else if !initials.isEmpty {
                Text(initials).font(.system(size: size * 0.38, weight: .semibold)).foregroundStyle(.white)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(hue: Double(thread.address.unicodeScalars.reduce(0) { ($0 &* 31 &+ Int($1.value)) % 360 }) / 360, saturation: 0.35, brightness: 0.7))
            } else {
                Image(systemName: "person.fill").font(.system(size: size * 0.45)).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color.secondary.opacity(0.18))
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
    }
}

private struct Bubble: View {
    let message: SmsMessage
    var showSender = false
    /// "Delivered" goes under the newest sent text only; "Not delivered" shows on any text.
    var showDelivered = false
    var canRetry = false
    var retry: () -> Void = {}
    var body: some View {
        HStack {
            if message.outgoing { Spacer(minLength: 60) }
            VStack(alignment: message.outgoing ? .trailing : .leading, spacing: 4) {
                if showSender {
                    Text(message.senderLabel).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        .padding(.leading, 6).padding(.top, 4)
                }
                ForEach(message.attachments) { a in
                    if a.isImage { MmsImageView(part: a.part) } else { AttachmentChip(attachment: a, outgoing: message.outgoing) }
                }
                if !message.body.isEmpty || message.attachments.isEmpty {
                    Text(message.body.isEmpty ? "MMS" : message.body)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12).padding(.vertical, 7)
                        .background(message.outgoing ? Color.accentColor : Color.secondary.opacity(0.18),
                                    in: RoundedRectangle(cornerRadius: 16))
                        .foregroundStyle(message.outgoing ? .white : .primary)
                        .opacity(message.pending || message.failed ? 0.6 : 1)
                }
                if message.failed {
                    HStack(spacing: 6) {
                        Label(message.error.isEmpty ? "Not sent" : message.error, systemImage: "exclamationmark.circle.fill")
                            .foregroundStyle(.red)
                        if canRetry { Button("Retry", action: retry).buttonStyle(.link) }
                    }
                    .font(.caption)
                } else if message.delivered == false {
                    Label("Not delivered", systemImage: "exclamationmark.circle")
                        .font(.caption).foregroundStyle(.orange)
                        .help("The network reported that this text couldn't be delivered")
                } else if showDelivered && message.delivered == true {
                    (Text("Delivered · ") + Text(message.date, style: .time)).font(.caption2).foregroundStyle(.secondary)
                } else {
                    Text(message.date, style: .time).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            if !message.outgoing { Spacer(minLength: 60) }
        }
    }
}

/// A picture from an MMS. Fetched from the phone when it scrolls into view; click to open it in Preview.
private struct MmsImageView: View {
    let part: Int64
    @EnvironmentObject var model: AppModel

    var body: some View {
        Group {
            if let image = model.mmsImages[part] {
                Image(nsImage: image).resizable().scaledToFit()
                    .frame(maxWidth: 240, maxHeight: 320)
                    .clipShape(RoundedRectangle(cornerRadius: 14))
                    .onTapGesture { if let url = model.exportMmsImage(part, toDownloads: false) { NSWorkspace.shared.open(url) } }
                    // Drag the photo into any Mac app (it's written to a temporary JPEG first).
                    .onDrag { model.exportMmsImage(part, toDownloads: false).flatMap { NSItemProvider(contentsOf: $0) } ?? NSItemProvider() }
                    .contextMenu {
                        Button("Open in Preview") { if let url = model.exportMmsImage(part, toDownloads: false) { NSWorkspace.shared.open(url) } }
                        Button("Save to Downloads") {
                            if let url = model.exportMmsImage(part, toDownloads: true) { NSWorkspace.shared.activateFileViewerSelecting([url]) }
                        }
                        Button("Copy") {
                            NSPasteboard.general.clearContents()
                            NSPasteboard.general.writeObjects([image])
                        }
                    }
                    .help("Click to open in Preview, or drag it into another app")
            } else {
                RoundedRectangle(cornerRadius: 14).fill(Color.secondary.opacity(0.15))
                    .frame(width: 180, height: 135)
                    .overlay {
                        if model.mmsFailed.contains(part) {
                            VStack(spacing: 4) {
                                Image(systemName: "photo").font(.title2)
                                Text(model.connected ? "Couldn't load photo" : "Photo").font(.caption)
                            }
                            .foregroundStyle(.secondary)
                        } else {
                            ProgressView().controlSize(.small)
                        }
                    }
                    .onAppear { model.loadMmsImage(part) }
                    .onChange(of: model.connected) { _, now in if now { model.loadMmsImage(part) } }
            }
        }
    }
}

/// A non-picture MMS part (video, audio, contact card): shown by name, open it on the phone.
private struct AttachmentChip: View {
    let attachment: MmsAttachment
    let outgoing: Bool

    private var symbol: String {
        if attachment.mime.hasPrefix("video/") { return "film" }
        if attachment.mime.hasPrefix("audio/") { return "waveform" }
        if attachment.mime.contains("vcard") { return "person.crop.square" }
        return "paperclip"
    }

    var body: some View {
        Label(attachment.label, systemImage: symbol)
            .font(.callout)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 16))
            .help("Open this message on your phone to see the \(attachment.label.lowercased())")
    }
}

private struct NewMessageView: View {
    @EnvironmentObject var model: AppModel
    @State private var to = ""
    @State private var picked: ContactMatch?
    @State private var body_ = ""
    @State private var searchTask: DispatchWorkItem?
    let cancel: () -> Void
    let send: (_ to: String, _ body: String) -> Void

    /// Suggestions for what's typed now (the phone answers each search; stale answers are ignored).
    private var suggestions: [ContactMatch] {
        let q = to.trimmingCharacters(in: .whitespaces)
        guard picked == nil, !q.isEmpty, model.contactMatches.query == q else { return [] }
        return model.contactMatches.results
    }

    var body: some View {
        Form {
            Section {
                TextField("To (name or phone number)", text: $to)
                    .onChange(of: to) { _, value in
                        if let p = picked, value != p.number { picked = nil }
                        searchTask?.cancel()
                        guard picked == nil else { return }
                        // Wait for a pause in typing, so one search goes to the phone, not one per key.
                        let task = DispatchWorkItem { model.searchContacts(value) }
                        searchTask = task
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3, execute: task)
                    }
                if let p = picked {
                    Label("\(p.name) · \(p.label)", systemImage: "person.crop.circle.badge.checkmark")
                        .foregroundStyle(.secondary)
                }
                ForEach(suggestions) { c in
                    Button {
                        picked = c
                        to = c.number
                    } label: {
                        HStack {
                            Image(systemName: "person.crop.circle").foregroundStyle(.secondary)
                            Text(c.name)
                            Spacer()
                            Text("\(c.label)  \(c.number)").foregroundStyle(.secondary).font(.callout)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            TextField("Message", text: $body_, axis: .vertical).lineLimit(3...8)
            HStack {
                Spacer()
                Button("Cancel", action: cancel)
                Button("Send") { send(to.trimmingCharacters(in: .whitespaces), body_) }
                .buttonStyle(.borderedProminent)
                .disabled(to.isEmpty || body_.isEmpty || !to.contains(where: \.isNumber))
            }
        }
        .formStyle(.grouped)
        .padding()
    }
}

// MARK: - Notifications

struct NotificationsView: View {
    enum Scope: String, CaseIterable, Identifiable { case current = "On Phone", history = "History"; var id: String { rawValue } }

    @EnvironmentObject var model: AppModel
    @State private var scope: Scope = .current
    @State private var search = ""
    @State private var app: String? // package name, nil = all apps

    private var source: [PhoneNotification] { scope == .current ? model.notifications : model.notificationHistory }

    private var filtered: [PhoneNotification] {
        source.filter { n in
            (app == nil || n.pkg == app) &&
                (search.isEmpty || n.title.localizedCaseInsensitiveContains(search)
                    || n.text.localizedCaseInsensitiveContains(search) || n.app.localizedCaseInsensitiveContains(search))
        }
    }

    /// Apps in the current list, with counts, for the filter menu.
    private var apps: [(pkg: String, name: String, count: Int)] {
        Dictionary(grouping: source, by: \.pkg)
            .map { (pkg: $0.key, name: $0.value.first?.app ?? $0.key, count: $0.value.count) }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Picker("", selection: $scope) {
                    ForEach(Scope.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize()
                TextField("Search notifications", text: $search).textFieldStyle(.roundedBorder)
                Menu {
                    Button("All Apps") { app = nil }
                    Divider()
                    ForEach(apps, id: \.pkg) { a in
                        Button { app = a.pkg } label: { Text("\(a.name) (\(a.count))") }
                    }
                } label: {
                    Label(apps.first(where: { $0.pkg == app })?.name ?? "All Apps", systemImage: "line.3.horizontal.decrease.circle")
                }
                .fixedSize()
                if scope == .history {
                    Button("Clear") { model.notificationHistory.removeAll() }
                        .disabled(model.notificationHistory.isEmpty)
                }
            }
            .padding(8)
            Divider()
            List {
                ForEach(filtered) { n in
                    // History items may already be gone from the phone, so they show without action buttons.
                    let active = scope == .current || model.notifications.contains(where: { $0.id == n.id })
                    NotificationRow(n: n, actionable: active).padding(.vertical, 4)
                        .opacity(active ? 1 : 0.75)
                }
            }
            .overlay {
                if filtered.isEmpty {
                    Text(emptyText).foregroundStyle(.secondary)
                }
            }
        }
        .onChange(of: scope) { _, _ in if let a = app, !source.contains(where: { $0.pkg == a }) { app = nil } }
        .navigationTitle("Notifications")
    }

    private var emptyText: String {
        if !search.isEmpty || app != nil { return "No matching notifications" }
        if scope == .current { return "No notifications from your phone" }
        return NotificationHistoryStore.enabled ? "Notifications you get appear here" : "Notifications you get this session appear here"
    }
}

// MARK: - Files

struct FilesView: View {
    @EnvironmentObject var model: AppModel
    @State private var targeted = false
    @State private var received: [ReceivedFile] = []
    /// Received files selected in the list (⌘-click / ⇧-click / ⌘A), for Copy, Send Back and Trash on several at once.
    @State private var selection: Set<URL> = []

    var body: some View {
        VStack(spacing: 12) {
            VStack(spacing: 8) {
                Image(systemName: "arrow.up.doc").font(.system(size: 30)).foregroundStyle(.secondary)
                Text("Drop files here to send them to your phone").font(.headline)
                Text("They're saved in Downloads/Conduit on the phone.")
                    .font(.callout).foregroundStyle(.secondary).multilineTextAlignment(.center)
                Button("Choose Files…") { FileTransfer.shared.chooseAndSend() }
            }
            .frame(maxWidth: .infinity, minHeight: 150)
            .background(RoundedRectangle(cornerRadius: 14).strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [6]))
                .foregroundStyle(targeted ? Color.accentColor : .secondary.opacity(0.4)))
            .onDrop(of: [.fileURL], isTargeted: $targeted) { providers in
                for p in providers {
                    _ = p.loadObject(ofClass: URL.self) { url, _ in
                        if let url { DispatchQueue.main.async { FileTransfer.shared.send([url]) } }
                    }
                }
                return true
            }
            List(selection: $selection) {
                let active = model.transfers.filter { !$0.done || $0.error != nil || !$0.incoming }
                if !active.isEmpty {
                    Section("This session") {
                        ForEach(active) { t in
                            TransferRow(t: t)
                                .contextMenu {
                                    if let url = t.url, t.error == nil { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) } }
                                }
                        }
                    }
                }
                Section {
                    ForEach(received) { f in
                        ReceivedFileRow(file: f).tag(f.url)
                    }
                } header: {
                    HStack {
                        Text("From your phone")
                        Spacer()
                        Button("Open Folder") { NSWorkspace.shared.open(FileTransfer.shared.downloadsFolder) }
                            .buttonStyle(.link).font(.caption)
                    }
                } footer: {
                    if !received.isEmpty {
                        Text("Drag a file into any app, or double-click to open it. ⌘-click or ⇧-click to select several, then right-click or press ⌘C to copy them all and paste into Finder, Mail or a chat. Files you share from the phone are kept in ~/Downloads/Conduit.")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .contextMenu(forSelectionType: URL.self) { urls in
                fileMenu(files(urls))
            } primaryAction: { urls in
                files(urls).forEach { NSWorkspace.shared.open($0) }
            }
            .onCopyCommand { files(selection).compactMap { NSItemProvider(contentsOf: $0) } }
            .onDeleteCommand { trash(files(selection)) }
            .overlay {
                if received.isEmpty && model.transfers.isEmpty {
                    Text("Files and photos you share from the phone appear here").foregroundStyle(.secondary)
                }
            }
        }
        .padding()
        .navigationTitle("Files")
        .onAppear(perform: reload)
        // A file finished arriving (or one was deleted from the list): show the folder as it is now.
        .onChange(of: model.transfers.filter { $0.incoming && $0.done }.count) { _, _ in reload() }
    }

    private func reload() {
        let inProgress = Set(model.transfers.filter { $0.incoming && !$0.done }.compactMap { $0.url?.standardizedFileURL })
        received = ReceivedFile.list(in: FileTransfer.shared.downloadsFolder, excluding: inProgress)
        let present = Set(received.map(\.url))
        selection = selection.intersection(present)
    }

    /// The received files among `urls`, in list order (newest first).
    private func files(_ urls: Set<URL>) -> [URL] {
        received.map(\.url).filter { urls.contains($0) }
    }

    @ViewBuilder
    private func fileMenu(_ urls: [URL]) -> some View {
        if !urls.isEmpty {
            let many = urls.count > 1
            Button(many ? "Open \(urls.count) Files" : "Open") { urls.forEach { NSWorkspace.shared.open($0) } }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(urls) }
            Button(many ? "Copy \(urls.count) Files" : "Copy") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.writeObjects(urls.map { $0 as NSURL })
            }
            Button(many ? "Send \(urls.count) Files Back to Phone" : "Send Back to Phone") { FileTransfer.shared.send(urls) }
            Divider()
            Button(many ? "Move \(urls.count) Files to Trash" : "Move to Trash") { trash(urls) }
        }
    }

    private func trash(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        NSWorkspace.shared.recycle(urls) { _, _ in DispatchQueue.main.async(execute: reload) }
    }
}

/// A file in ~/Downloads/Conduit (sent from the phone, or an MMS picture saved there).
struct ReceivedFile: Identifiable, Equatable {
    var id: URL { url }
    let url: URL
    let date: Date
    let size: Int

    /// The newest 50 files in the folder, newest first.
    static func list(in folder: URL, excluding: Set<URL>) -> [ReceivedFile] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isRegularFileKey]
        let urls = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys,
                                                                   options: [.skipsHiddenFiles])) ?? []
        return urls.compactMap { url -> ReceivedFile? in
            guard !excluding.contains(url.standardizedFileURL),
                  let v = try? url.resourceValues(forKeys: Set(keys)), v.isRegularFile == true else { return nil }
            return ReceivedFile(url: url, date: v.contentModificationDate ?? .distantPast, size: v.fileSize ?? 0)
        }
        .sorted { $0.date > $1.date }
        .prefix(50).map { $0 }
    }
}

private struct ReceivedFileRow: View {
    let file: ReceivedFile

    var body: some View {
        HStack(spacing: 10) {
            FileThumbnail(url: file.url, size: 36)
            VStack(alignment: .leading, spacing: 2) {
                Text(file.url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                HStack(spacing: 4) {
                    Text(file.date, format: .relative(presentation: .named))
                    Text("·")
                    Text(Int64(file.size), format: .byteCount(style: .file))
                }
                .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(.vertical, 2)
        .contentShape(Rectangle())
        // Drag straight into Mail, Photos, Slack, a Finder window… (Open, Copy, Trash: the list's context menu.)
        .onDrag { NSItemProvider(contentsOf: file.url) ?? NSItemProvider() }
        .help("Drag into any app, or double-click to open")
    }
}

/// A Quick Look thumbnail (photos, PDFs, videos), or the file's Finder icon until one is ready.
struct FileThumbnail: View {
    let url: URL
    let size: CGFloat
    @State private var image: NSImage?

    var body: some View {
        Image(nsImage: image ?? NSWorkspace.shared.icon(forFile: url.path))
            .resizable().scaledToFill()
            .frame(width: size, height: size)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .task(id: url) {
                let scale = NSScreen.main?.backingScaleFactor ?? 2
                let request = QLThumbnailGenerator.Request(fileAt: url, size: CGSize(width: size, height: size),
                                                           scale: scale, representationTypes: .thumbnail)
                if let rep = try? await QLThumbnailGenerator.shared.generateBestRepresentation(for: request) {
                    image = rep.nsImage
                }
            }
    }
}
