# Changelog

Newest first. Each release's build number is the commit count on `main`.

## Week of 2027-01-02
- **Declined calls aren't "missed":** if you decline a call on the phone itself (or it's blocked), the Mac no longer shows a "Missed call" banner for it. Calls that really ring out still do.
- **"Delivered" for picture messages:** a photo or group message you sent shows **Delivered** under it on the Mac once the other phone has downloaded it (when your carrier sends delivery reports and your SMS app keeps them).
- **Fix:** delivery and read reports for picture messages no longer show up as empty "MMS" bubbles or bump a conversation to the top of the list.

## Week of 2026-12-26
- **Your phone's Do Not Disturb quiets the Mac too:** while the phone is on Do Not Disturb (or a Mode that silences notifications), its notifications still reach the Mac but go quietly into Notification Center, with no banner or sound. The menu bar panel shows a moon while it's on. Calls still ring. Turn it off in Settings → Notifications → Do Not Disturb.
- **Work with several received files at once:** in the Files view, ⌘-click or ⇧-click to select several (or ⌘A), then right-click to open, copy, send back or trash them all. ⌘C copies them so you can paste them all into Finder, Mail or a chat, and the Delete key moves them to the Trash.
- **Fix:** declining a call from the Mac no longer shows a "Missed call" banner straight after.

## Week of 2026-12-19
- **"Delivered" under your texts:** a text you send from the Mac now shows **Delivered** under it once the network confirms it reached the other phone. If the network gives up, it says **Not delivered** and the Mac lets you know. (Some carriers don't send delivery reports; then you just see the time, as before.)
- **Drag phone files into any Mac app:** the Files view now lists everything you've shared from the phone, with thumbnails, even after a restart. Drag a photo or file straight into Mail, Slack, Photos or a Finder window, double-click to open it, or right-click to copy, send it back, or move it to the Trash.
- **Drag picture messages out** of a Messages conversation into another app, too.
- **Fix:** if the link drops while a file is coming from the phone, the broken half-file is no longer left in Downloads/Conduit; the Files view says to send it again.

## Week of 2026-12-12
- **See what's playing on your Mac** from the phone: the Remote's media controls now show the song and artist playing in Music or Spotify on the Mac, and the play button shows whether it's playing or paused. It only updates while that screen is open, so it costs no battery in your pocket.
- **Keep notification history** across restarts (optional): Settings → Notifications → History on the Mac. Off by default, because it saves notification text on the Mac; turning it off deletes it.
- **Know when a text didn't go:** a text sent from the Mac that fails now says so under its bubble, with the reason (no signal, airplane mode…) and a **Retry** button, instead of staying faded.
- **New Message opens the conversation** after you send, so you can see the text go through and keep chatting.
- **Fix:** a text sent to a number written differently from the phone's copy (07700… vs +447700…) now shows up as sent in the open conversation without reopening it.

## Week of 2026-12-05
- **Picture messages arrive live** on the Mac: a new photo or group text shows up in Messages (and in an open conversation) right away, instead of on the next refresh.
- **Who said what in group texts:** each sender's name now appears above their messages in a group conversation.
- **Safer group replies:** in a group conversation the Mac now tells you that a reply goes to one person only as a text, so you don't accidentally answer the whole group privately. Reply to the group on the phone.
- **Contact photos on message banners:** Mac notifications for texts and chats (Messages, WhatsApp and other messaging apps) show the sender's picture instead of the app icon.
- **1×1 "Send clipboard" widget** for Android: one tap sends what you copied to the Mac. Long-press the home screen → Widgets → Conduit → Send clipboard.

## Week of 2026-11-28
- **Picture messages and group texts in Messages** on the Mac: photos show right in the conversation (click one to open it in Preview, right-click to save or copy), and conversations whose latest message is an MMS now show up in the list. Videos and other attachments show as a label for now — open those on the phone.
- **Pick a contact in New Message:** start typing a name in the "To" field and choose from your phone's contacts.
- **Mac text shortcuts in the mirror window:** ⌘A selects all, ⌥← / ⌥→ jump by word, ⌘← / ⌘→ (or Home / End) go to the start or end of the line, ⌥⌫ and ⌘⌫ delete a word or line, and fn-⌫ deletes forward. **⌘C / ⌘X** copy the text selected on the phone straight to the Mac clipboard.
- **Fix:** when two texts arrived within a second of each other, only the second one appeared in an open conversation on the Mac. Now both do.

## Week of 2026-11-21
- **Home-screen widget** for Android: see whether the link is up and your Mac's battery, and tap to **send your clipboard**, **mirror the screen** or **find your Mac**. Long-press the home screen → Widgets → Conduit.
- **Keyboard and trackpad in the mirror window:** arrow keys and Tab move around the phone like a D-pad (in a text field they move the cursor; hold Shift to select), and pinching on the trackpad pinch-zooms on the phone.
- **Mirror window sizes:** the window remembers its size separately for the folded screen, the unfolded screen and landscape.
- **Smoother remote:** taps on the Remote, trackpad and buttons are sent in the background, so a slow Wi-Fi moment can't freeze the app, and a failed send now reconnects cleanly instead of leaving a broken link.

## Week of 2026-11-14
- **Contact photos in Messages** on the Mac, with coloured initials for contacts without a photo.
- **Read on the Mac, cleared on the phone:** opening a conversation on the Mac clears its notification on the phone, and the unread dot no longer comes back after a refresh. Right-click a thread for **Mark as Read**.
- **Clipboard history:** the last 20 things copied on the Mac or sent from the phone, in the menu bar panel. Click one to copy it again, or send it to the phone. Kept in memory only; turn it off in Settings.
- **Notification history:** an **On Phone / History** switch, search, and a per-app filter in the Notifications view.
- **Fix:** notifications no longer pop up a second time on the Mac every time the phone reconnects.

## Fewer security warnings
- **Android:** before an update, a one-time explanation of Google Play Protect's "App scan recommended" prompt (tap **Scan app**).
  Builds can now include Google's developer-verification snippet, so Play Protect recognises Conduit once it's registered.
- **Mac:** builds are signed with Developer ID and notarized by Apple once those credentials are added, so there's no Gatekeeper warning on install.

## Foldable support
- **Laptop mode:** half-fold the phone on a desk and the Remote turns into a tiny laptop, with keys above the hinge and a full-width trackpad below.
- **Book posture:** hold it half-open like a book, and Home and the Remote split cleanly at the hinge.
- **Tabletop Home:** status on the upper half, controls within thumb reach on the lower half, plus a one-tap "be the webcam" prompt when the phone is standing up.

## Week of 2026-11-12
- **Missed calls** on the Mac, with a Call Back button.
- **Send to Phone** in every Mac app's Services menu (files from Finder, links, text).
- **Global shortcuts** on the Mac: ⌥⌘M mirror, ⌥⌘T send tab, ⌥⌘F find phone, ⌥⌘U send files.
- **Mirror window:** save a screenshot to the Desktop (⌘S) and keep the window on top.
- **Only when locked:** an optional setting to skip mirroring notifications while you're using the phone.
- **Unread badges** for Messages and Notifications in the Mac window.

## 1.0.14
- Background battery: 90 s keepalive (3 min in Battery Saver); the Mac never pings; no retries off Wi-Fi; direct reconnect before mDNS; back-off up to 5 min; reconnect on unlock.
- Low-battery alerts both ways, a Mirror to Mac Quick Settings tile, and a new app icon.

## 1.0.9 – 1.0.13
- In-app updates for both apps, stable signing, redesigned Android UI, and Find my Mac.
