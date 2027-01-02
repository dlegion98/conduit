# Roadmap

A backlog for the weekly improvement runs. Pick from the top, move done items to CHANGELOG.md,
and add new ideas as they come up. Keep the rule: **small, safe, shippable increments**.

## Next up
- [x] Contact photos and names in Mac Messages; mark threads read on the phone. (2026-11-14: reading on the Mac clears the
  conversation's notification on the phone; Android only lets the default SMS app change the read flag itself.)
- [x] MMS/image messages in Messages (view only first). (2026-11-28: pictures load on demand; video/audio/vCard show as a
  label. New incoming MMS don't push live yet — they appear on the next refresh, and the notification still mirrors.)
- [x] MMS: push new picture messages live (observe the MMS table like SMS), and show who sent each message in group threads.
  (2026-12-05: downloaded incoming MMS push as `sms-received`; replies in a group thread now warn that they go to one
  person only.)
- [ ] MMS: reply to a whole group from the Mac (send as a group MMS to every participant; needs the thread's recipient
  list and MMS sending, which only the default SMS app can do reliably — investigate).
- [ ] MMS: send a photo from the Mac (drag an image into a conversation).
- [x] Mirror: map Mac arrow keys/Tab to Android D-pad, and pinch-to-zoom from the trackpad. (2026-11-21: arrows move the
  cursor in text fields, Shift extends the selection; the pinch is sent when the trackpad gesture ends, not live.)
- [ ] Webcam: resolution/fps picker, 4:3 option, auto-start when an app opens Conduit Camera. (2026-11-21: skipped again —
  4:3 needs a second format in the ConduitCamera system extension, which can't be tested from CI. Do it in a run that can
  be checked on the Mac, together with auto-start.)
- [x] Notification history search and per-app filters on the Mac. (2026-11-14)
- [x] Clipboard history (last 20 items) in the Mac menu bar panel. (2026-11-14, in memory only)
- [x] Phone → Mac: share photos straight into a Mac app (drag out of the Files view). (2026-12-19: the Files view lists
  ~/Downloads/Conduit with Quick Look thumbnails; rows and MMS pictures drag into any app.)
- [x] Files: work with several received files at once. (2026-12-26: multi-select with Open/Copy/Send Back/Trash for the
  selection, ⌘C copies them all as files, Delete trashes them. Dragging is still one file per row.)
- [ ] Files: drag several selected files in one go (SwiftUI's `onDrag` is one item per row; needs an NSTableView-backed
  list, or `dragContainer` once CI builds with the macOS 26 SDK).
- [x] Mac media now-playing → phone (control Mac music from the phone's Remote tab). (2026-12-12: Music and Spotify, from
  their own change announcements; pushed only while the media panel is on screen. No artwork or progress yet.)
- [x] Android home-screen widget: link status, plus quick buttons (send clipboard, mirror, find Mac). (2026-11-21)
- [x] Do Not Disturb sync, phone → Mac. (2026-12-26: new `dnd` message from the listener's `onInterruptionFilterChanged`;
  the Mac posts phone notifications as `.passive` while it's on. Mac Focus already silences them, as they're ordinary
  Mac notifications.)
- [ ] Do Not Disturb sync, Mac → phone: Focus on the Mac turns on the phone's DND (needs the Mac's Focus state, which
  only `INFocusStatusCenter` exposes and it needs a new entitlement, plus Notification Policy access on the phone).
- [ ] Hotspot: one tap on the Mac to turn on the phone's hotspot (if possible without root).
- [ ] Localisation: Italian and Spanish.
- [x] Calls: a call declined on the phone itself still shows "Missed call" on the Mac. (2027-01-02: after a call rings out
  the phone watches the call log for that call's row (observer, ≤ 5 s) and sends `call-outcome`; the Mac waits up to 8 s.
  Check on the Fold that Samsung's dialer logs declines as `REJECTED_TYPE` (5); other types still count as missed.)
- [ ] Calls: a small call history on the Mac (recent calls from the phone's log with Call Back), now that the call log is
  read anyway.

- [ ] Fold: show webcam status/preview on the cover screen while unfolded (Jetpack WindowAreaController rear display), if Samsung supports it.
- [x] Fold: Mac mirror window remembers separate sizes for folded vs unfolded. (2026-11-21, landscape too)
- [x] Messages: contact photos on SMS notification banners. (2026-12-05: any messaging app's notification sends its
  large icon as `photo`; the Mac banner uses it instead of the app icon.)
- [x] Messages: pick a contact by name in New Message (phone-side contact search). (2026-11-28)
- [x] Notification history: optional "keep across restarts" (off by default, since it would write message text to disk).
  (2026-12-12: Settings → Notifications → History; 500 items in Application Support, mode 600, deleted when turned off.)
- [ ] Mirror: live pinch (stream the gesture with `willContinue` strokes instead of replaying it at the end).
- [x] Mirror: ⌘A / ⌥-arrow word jumps / Home-End in phone text fields. (2026-11-28, plus ⌥⌫/⌘⌫, forward delete, and ⌘C/⌘X
  copying the phone's selection to the Mac clipboard)
- [ ] Mirror: ⌥↑/↓ and ⌘↑/↓ in multi-line fields move by line using the field's layout (needs per-line positions from
  accessibility; today ⌘↑/↓ jump to the start/end of the text and plain ↑/↓ are a D-pad press).
- [x] Widget: a 1x1 "send clipboard" variant. (2026-12-05)
- [ ] Widget: Mac battery on a lock-screen/cover-screen widget version.
- [ ] Mac now playing: artwork and a progress bar (Music's announcement has neither; needs a one-off AppleScript query, which
  asks for Automation permission), and the song that was already playing when Conduit started (same).
- [ ] Mac now playing: browser audio (YouTube, SoundCloud in Safari/Chrome) — no public API since macOS 15.4 restricted
  MediaRemote; the media keys still control it.
- [x] Messages: show "Delivered" under texts sent from the Mac (request a delivery report; carriers vary). (2026-12-19:
  `sms-delivered` live, plus `delivered` from the SMS database's status column, so texts sent with Samsung Messages'
  own delivery reports show it too. Check on the Fold that the status column is updated for texts sent by Conduit.)
- [x] Messages: "Delivered" for picture messages. (2027-01-02: from the delivery-report rows (`m_type` 134, status 129)
  the default SMS app stores, matched by `m_id`; only works if Samsung Messages keeps them — check on the Fold. The same
  change stops those report rows from showing as empty "MMS" bubbles.)
- [ ] Messages: "Read" for picture messages from read reports (`m_type` 136), if the carrier and the other phone send them.
- [ ] MMS live push: if the phone is set not to auto-download MMS, a message downloaded later in place (same row) isn't
  pushed live; it still shows on the next refresh. Check on the Fold whether Samsung Messages re-uses the row.

## Ideas / needs investigation
- Call audio routing (macOS has no hands-free profile; possibly via a virtual audio device).
- RCS threads (no public API; notifications already work).
- Bluetooth fallback when Wi-Fi is unavailable.
