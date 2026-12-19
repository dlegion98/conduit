package dev.conduit.feature

import android.Manifest
import android.app.Activity
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.Telephony
import android.telephony.SmsManager
import dev.conduit.net.LinkManager
import org.json.JSONArray
import org.json.JSONObject
import kotlinx.coroutines.launch

/**
 * SMS threads and messages for the Mac's Messages view, sending, and new-message pushes.
 * RCS chats in Google Messages aren't in the SMS database; those still arrive as
 * mirrored notifications, and you can reply to them from the Mac.
 */
object SmsHandler {
    private const val ACTION_SENT = "dev.conduit.SMS_SENT"
    private const val ACTION_DELIVERED = "dev.conduit.SMS_DELIVERED"
    /** A fresh request code per text, so two quick texts to one number don't share (and overwrite) a PendingIntent. */
    private var nextRequest = 0
    private var lastSeenDate = 0L
    private var lastMmsId = 0L
    private var observer: ContentObserver? = null
    private var mmsObserver: ContentObserver? = null

    private val sentReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val ok = resultCode == Activity.RESULT_OK
            LinkManager.send("sms-sent") {
                put("address", intent.getStringExtra("address") ?: "")
                put("ok", ok)
                if (!ok) put("error", sendError(resultCode))
            }
        }
    }

    /**
     * The carrier's delivery report for a text sent from the Mac. The status is in the report's PDU:
     * on GSM/LTE 0x00-0x1F means delivered, 0x20-0x3F means the network is still trying (another report
     * follows), 0x40 and up means it gave up. On CDMA 0 means delivered.
     */
    private val deliveredReceiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val pdu = intent.getByteArrayExtra("pdu") ?: return
            val format = intent.getStringExtra("format") ?: "3gpp"
            val status = runCatching { android.telephony.SmsMessage.createFromPdu(pdu, format)?.status }.getOrNull() ?: return
            val delivered = when {
                format == "3gpp2" -> status == 0
                status in 0x20..0x3F -> return // still trying
                else -> status in 0x00..0x1F
            }
            LinkManager.send("sms-delivered") {
                put("address", intent.getStringExtra("address") ?: "")
                put("body", intent.getStringExtra("body") ?: "")
                put("ok", delivered)
            }
        }
    }

    /** A short reason the Mac can show under the failed bubble. */
    private fun sendError(code: Int): String = when (code) {
        SmsManager.RESULT_ERROR_RADIO_OFF -> "Not sent: the phone is in airplane mode"
        SmsManager.RESULT_ERROR_NO_SERVICE -> "Not sent: no mobile signal"
        SmsManager.RESULT_ERROR_NULL_PDU, SmsManager.RESULT_INVALID_SMS_FORMAT -> "Not sent: the phone couldn't encode this text"
        SmsManager.RESULT_ERROR_LIMIT_EXCEEDED -> "Not sent: too many texts in a row, try again shortly"
        SmsManager.RESULT_INVALID_ARGUMENTS, SmsManager.RESULT_ERROR_FDN_CHECK_FAILURE -> "Not sent: check the number"
        else -> "Not sent (error $code)"
    }

    private fun allowed(context: Context, perm: String) =
        context.checkSelfPermission(perm) == PackageManager.PERMISSION_GRANTED

    fun register(context: Context) {
        context.registerReceiver(sentReceiver, IntentFilter(ACTION_SENT), Context.RECEIVER_NOT_EXPORTED)
        context.registerReceiver(deliveredReceiver, IntentFilter(ACTION_DELIVERED), Context.RECEIVER_NOT_EXPORTED)
        if (!allowed(context, Manifest.permission.READ_SMS)) return
        lastSeenDate = latestInbox(context)?.optLong("date") ?: System.currentTimeMillis()
        val handler = Handler(Looper.getMainLooper())
        var pending: Runnable? = null
        observer = object : ContentObserver(handler) {
            override fun onChange(selfChange: Boolean) {
                pending?.let(handler::removeCallbacks)
                pending = Runnable { LinkManager.scope.launch { checkNew(context) } }.also { handler.postDelayed(it, 600) }
            }
        }.also { context.contentResolver.registerContentObserver(Telephony.Sms.CONTENT_URI, true, it) }
        // Picture messages and group texts live in the MMS table. Same idea: the provider tells us when it
        // changes (no polling), and a short debounce lets the message's parts land before we read it.
        lastMmsId = Mms.latestId(context)
        var pendingMms: Runnable? = null
        mmsObserver = object : ContentObserver(handler) {
            override fun onChange(selfChange: Boolean) {
                pendingMms?.let(handler::removeCallbacks)
                pendingMms = Runnable { LinkManager.scope.launch { checkNewMms(context) } }.also { handler.postDelayed(it, 1500) }
            }
        }.also {
            context.contentResolver.registerContentObserver(Telephony.Mms.CONTENT_URI, true, it)
            // Some providers only announce the combined conversation URI; a changed SMS just costs one cheap id query.
            context.contentResolver.registerContentObserver(Telephony.MmsSms.CONTENT_URI, true, it)
        }
    }

    /** Pushes newly downloaded incoming MMS as `sms-received`, with `mms`, `id` and `attachments` so the Mac can show the picture. */
    @Synchronized
    private fun checkNewMms(context: Context) {
        val (fresh, resume) = Mms.newIncoming(context, lastMmsId)
        lastMmsId = maxOf(lastMmsId, resume)
        for (m in fresh) {
            LinkManager.send("sms-received") {
                put("threadId", m.threadId)
                put("address", m.address)
                put("name", Contacts.nameFor(context, m.address))
                put("body", m.text)
                put("date", m.date)
                put("id", -m.id)
                put("mms", true)
                put("attachments", m.attachments)
                put("snippet", Mms.snippet(m.text, m.attachments))
            }
        }
    }

    fun unregister(context: Context) {
        runCatching { context.unregisterReceiver(sentReceiver) }
        runCatching { context.unregisterReceiver(deliveredReceiver) }
        observer?.let { context.contentResolver.unregisterContentObserver(it) }
        observer = null
        mmsObserver?.let { context.contentResolver.unregisterContentObserver(it) }
        mmsObserver = null
    }

    /**
     * Pushes every inbox message newer than the last one pushed (oldest first), so two texts that
     * arrive within the debounce window both reach the Mac, not just the newest.
     */
    private fun checkNew(context: Context) {
        val fresh = ArrayList<JSONObject>()
        runCatching {
            context.contentResolver.query(
                Telephony.Sms.Inbox.CONTENT_URI,
                arrayOf(Telephony.Sms.THREAD_ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE),
                "${Telephony.Sms.DATE} > ?", arrayOf(lastSeenDate.toString()), "${Telephony.Sms.DATE} DESC"
            )?.use { c ->
                while (c.moveToNext() && fresh.size < 20) {
                    fresh += JSONObject().put("threadId", c.getLong(0)).put("address", c.getString(1) ?: "")
                        .put("body", c.getString(2) ?: "").put("date", c.getLong(3))
                }
            }
        }
        if (fresh.isEmpty()) return
        lastSeenDate = maxOf(lastSeenDate, fresh.first().getLong("date"))
        for (m in fresh.asReversed()) {
            LinkManager.send("sms-received") {
                put("threadId", m.getLong("threadId"))
                put("address", m.getString("address"))
                put("name", Contacts.nameFor(context, m.getString("address")))
                put("body", m.getString("body"))
                put("date", m.getLong("date"))
            }
        }
    }

    private fun latestInbox(context: Context): JSONObject? = runCatching {
        context.contentResolver.query(
            Telephony.Sms.Inbox.CONTENT_URI,
            arrayOf(Telephony.Sms.DATE),
            null, null, "${Telephony.Sms.DATE} DESC"
        )?.use { c ->
            if (!c.moveToFirst()) null else JSONObject().put("date", c.getLong(0))
        }
    }.getOrNull()

    fun sendThreads(context: Context) {
        if (!allowed(context, Manifest.permission.READ_SMS)) {
            LinkManager.send("error") { put("feature", "sms"); put("message", "Allow SMS permission in Conduit on your phone") }
            return
        }
        val seen = LinkedHashMap<Long, JSONObject>()
        context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(Telephony.Sms.THREAD_ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE, Telephony.Sms.READ, Telephony.Sms.TYPE),
            null, null, "${Telephony.Sms.DATE} DESC"
        )?.use { c ->
            var rows = 0
            while (c.moveToNext() && seen.size < 80 && rows++ < 5000) {
                val thread = c.getLong(0)
                if (seen.containsKey(thread)) continue
                val address = c.getString(1) ?: ""
                seen[thread] = JSONObject()
                    .put("threadId", thread)
                    .put("address", address)
                    .put("name", Contacts.nameFor(context, address))
                    .put("snippet", (c.getString(2) ?: "").take(140))
                    .put("date", c.getLong(3))
                    .put("read", c.getInt(4) == 1 || c.getInt(5) != Telephony.Sms.MESSAGE_TYPE_INBOX)
            }
        }
        // Picture messages and group texts live in the MMS table; a thread whose newest message is
        // an MMS (or that only has MMS) takes its preview from there.
        for (row in Mms.latestPerThread(context)) {
            val existing = seen[row.threadId]
            if (existing != null && existing.optLong("date") >= row.date) continue
            val address = existing?.optString("address")?.takeIf { it.isNotBlank() } ?: Mms.address(context, row.id, row.outgoing)
            seen[row.threadId] = JSONObject()
                .put("threadId", row.threadId)
                .put("address", address)
                .put("name", existing?.optString("name")?.takeIf { it.isNotBlank() } ?: Contacts.nameFor(context, address))
                .put("snippet", Mms.snippet(context, row))
                .put("date", row.date)
                .put("read", row.read)
        }
        val threads = seen.values.sortedByDescending { it.optLong("date") }.take(80)
        LinkManager.send("sms-threads") { put("threads", JSONArray(threads)) }
    }

    fun sendMessages(context: Context, threadId: Long) {
        if (!allowed(context, Manifest.permission.READ_SMS)) return
        val list = ArrayList<JSONObject>()
        context.contentResolver.query(
            Telephony.Sms.CONTENT_URI,
            arrayOf(Telephony.Sms._ID, Telephony.Sms.ADDRESS, Telephony.Sms.BODY, Telephony.Sms.DATE, Telephony.Sms.TYPE, Telephony.Sms.STATUS),
            "${Telephony.Sms.THREAD_ID} = ?", arrayOf(threadId.toString()), "${Telephony.Sms.DATE} DESC"
        )?.use { c ->
            while (c.moveToNext() && list.size < 200) {
                val outgoing = c.getInt(4) != Telephony.Sms.MESSAGE_TYPE_INBOX
                val m = JSONObject()
                    .put("id", c.getLong(0))
                    .put("address", c.getString(1) ?: "")
                    .put("body", c.getString(2) ?: "")
                    .put("date", c.getLong(3))
                    .put("outgoing", outgoing)
                // The carrier confirmed delivery (only when a delivery report was asked for, by Conduit or the SMS app).
                if (outgoing && !c.isNull(5) && c.getInt(5) == Telephony.Sms.STATUS_COMPLETE) m.put("delivered", true)
                list += m
            }
        }
        list += Mms.messagesFor(context, threadId)
        list.sortByDescending { it.optLong("date") }
        while (list.size > 200) list.removeAt(list.size - 1)
        list.reverse()
        LinkManager.send("sms-messages") {
            put("threadId", threadId)
            put("messages", JSONArray(list))
        }
    }

    /** Answers the Mac's `mms-image` request with one picture from a picture message. */
    fun sendMmsImage(context: Context, part: Long) {
        val image = if (allowed(context, Manifest.permission.READ_SMS)) Mms.image(context, part) else ""
        LinkManager.send("mms-image") { put("part", part); put("image", image) }
    }

    /** Answers the Mac's `contacts-search`: up to 12 phone numbers whose contact name or number matches. */
    fun searchContacts(context: Context, query: String) {
        LinkManager.send("contacts") {
            put("query", query)
            put("results", JSONArray(Contacts.search(context, query)))
        }
    }

    /** Answers the Mac's `contact-photos` request: one small JPEG per address ("" when there's no photo). */
    fun sendContactPhotos(context: Context, addresses: JSONArray?) {
        if (addresses == null) return
        val photos = JSONArray()
        for (i in 0 until minOf(addresses.length(), 40)) {
            val address = addresses.optString(i)
            if (address.isBlank()) continue
            photos.put(JSONObject().put("address", address).put("photo", Contacts.photoFor(context, address)))
        }
        LinkManager.send("contact-photos") { put("photos", photos) }
    }

    /**
     * A thread was read on the Mac. Android only lets the default SMS app change the read flag,
     * so try that quietly, then clear the conversation's notification from the messaging app
     * (which also clears the mirrored copy on the Mac).
     */
    fun markRead(context: Context, threadId: Long, address: String, name: String) {
        runCatching {
            val values = android.content.ContentValues().apply { put(Telephony.Sms.READ, 1); put(Telephony.Sms.SEEN, 1) }
            context.contentResolver.update(
                Telephony.Sms.Inbox.CONTENT_URI, values,
                "${Telephony.Sms.THREAD_ID} = ? AND ${Telephony.Sms.READ} = 0", arrayOf(threadId.toString())
            )
        }
        val packages = setOfNotNull(
            runCatching { Telephony.Sms.getDefaultSmsPackage(context) }.getOrNull(),
            "com.google.android.apps.messaging",
            "com.samsung.android.messaging",
        )
        val names = listOf(name, address, Contacts.nameFor(context, address)).filter { it.isNotBlank() }
        NotificationMirror.instance?.dismissConversation(packages, names)
    }

    fun sendSms(context: Context, address: String, body: String) {
        if (!allowed(context, Manifest.permission.SEND_SMS)) {
            LinkManager.send("sms-sent") { put("address", address); put("ok", false); put("error", "Allow SMS permission in Conduit on your phone") }
            return
        }
        val sms = context.getSystemService(SmsManager::class.java)
        val parts = sms.divideMessage(body)
        val request = synchronized(this) { nextRequest++ }
        val sentIntent = PendingIntent.getBroadcast(
            context, request * 2,
            Intent(ACTION_SENT).setPackage(context.packageName).putExtra("address", address),
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        // Ask the carrier for a delivery report on the last part, so the Mac can show "Delivered".
        // The network sends it on its own; nothing here wakes the phone or polls.
        val deliveredIntent = PendingIntent.getBroadcast(
            context, request * 2 + 1,
            Intent(ACTION_DELIVERED).setPackage(context.packageName).putExtra("address", address).putExtra("body", body),
            PendingIntent.FLAG_MUTABLE or PendingIntent.FLAG_UPDATE_CURRENT
        )
        val sent = ArrayList<PendingIntent?>(parts.size).apply {
            repeat(parts.size) { i -> add(if (i == parts.size - 1) sentIntent else null) }
        }
        val delivered = ArrayList<PendingIntent?>(parts.size).apply {
            repeat(parts.size) { i -> add(if (i == parts.size - 1) deliveredIntent else null) }
        }
        sms.sendMultipartTextMessage(address, null, parts, sent, delivered)
    }
}

