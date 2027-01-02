package dev.conduit.feature

import android.Manifest
import android.annotation.SuppressLint
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.content.pm.PackageManager
import android.database.ContentObserver
import android.os.Handler
import android.os.Looper
import android.provider.CallLog
import android.telecom.TelecomManager
import android.telephony.TelephonyManager
import dev.conduit.net.LinkManager

/**
 * Tells the Mac about incoming calls and answers or declines them on request.
 * Call audio stays on the phone (or whatever headset it's connected to).
 */
object CallHandler {
    private var lastState = ""
    private val main = Handler(Looper.getMainLooper())

    /** The newest call-log row id when the phone started ringing (-1 without call-log access). */
    private var ringStartLogId = -1L
    private var outcomeWatch: ContentObserver? = null
    private var watchContext: Context? = null
    private const val OUTCOME_TIMEOUT_MS = 5_000L

    private val receiver = object : BroadcastReceiver() {
        override fun onReceive(context: Context, intent: Intent) {
            val state = when (intent.getStringExtra(TelephonyManager.EXTRA_STATE)) {
                TelephonyManager.EXTRA_STATE_RINGING -> "ringing"
                TelephonyManager.EXTRA_STATE_OFFHOOK -> "offhook"
                else -> "idle"
            }
            @Suppress("DEPRECATION")
            val number = intent.getStringExtra(TelephonyManager.EXTRA_INCOMING_NUMBER)
            // Android sends the broadcast twice (with and without the number); skip the duplicate without it.
            if (state == lastState && number == null) return
            val changed = state != lastState
            val wasRinging = lastState == "ringing"
            lastState = state
            if (changed && state == "ringing") ringStartLogId = newestLogId(context)
            // Rang and stopped without being picked up: missed, declined on the phone, or blocked. The call log
            // says which, a moment later; tell the Mac to wait for `call-outcome` before showing "Missed call".
            val followUp = changed && wasRinging && state == "idle" && ringStartLogId >= 0
            LinkManager.send("call") {
                put("state", state)
                put("number", number ?: "")
                put("name", Contacts.nameFor(context, number))
                if (followUp) put("outcomeFollows", true)
            }
            if (followUp) watchOutcome(context.applicationContext)
        }
    }

    private fun canReadLog(context: Context) =
        context.checkSelfPermission(Manifest.permission.READ_CALL_LOG) == PackageManager.PERMISSION_GRANTED

    private fun newestLogId(context: Context): Long {
        if (!canReadLog(context)) return -1L
        return runCatching {
            context.contentResolver.query(CallLog.Calls.CONTENT_URI, arrayOf(CallLog.Calls._ID), null, null, "${CallLog.Calls._ID} DESC")
                ?.use { c -> if (c.moveToFirst()) c.getLong(0) else 0L }
        }.getOrNull() ?: -1L
    }

    /**
     * Waits (at most [OUTCOME_TIMEOUT_MS], only after a call that rang out) for the call's row in the call log and
     * reports its type to the Mac. Event-driven: a content observer, removed as soon as the row shows up.
     */
    private fun watchOutcome(context: Context) {
        stopWatch()
        val after = ringStartLogId
        watchContext = context
        val observer = object : ContentObserver(main) {
            override fun onChange(selfChange: Boolean) { if (reportOutcome(context, after, false)) stopWatch() }
        }
        outcomeWatch = observer
        runCatching { context.contentResolver.registerContentObserver(CallLog.Calls.CONTENT_URI, true, observer) }
        main.postDelayed(timeout, OUTCOME_TIMEOUT_MS)
        if (reportOutcome(context, after, false)) stopWatch() // already written
    }

    private val timeout = Runnable {
        watchContext?.let { reportOutcome(it, ringStartLogId, true) }
        stopWatch()
    }

    private fun stopWatch() {
        main.removeCallbacks(timeout)
        outcomeWatch?.let { o -> watchContext?.let { runCatching { it.contentResolver.unregisterContentObserver(o) } } }
        outcomeWatch = null
        watchContext = null
    }

    /** Sends `call-outcome` if the call's row is there (or, when [final], "unknown"). Returns whether it sent. */
    private fun reportOutcome(context: Context, afterId: Long, final: Boolean): Boolean {
        val row = runCatching {
            context.contentResolver.query(
                CallLog.Calls.CONTENT_URI, arrayOf(CallLog.Calls.TYPE, CallLog.Calls.NUMBER),
                "${CallLog.Calls._ID} > ?", arrayOf(afterId.toString()), "${CallLog.Calls._ID} DESC"
            )?.use { c -> if (c.moveToFirst()) c.getInt(0) to (c.getString(1) ?: "") else null }
        }.getOrNull()
        if (row == null && !final) return false
        val outcome = when (row?.first) {
            CallLog.Calls.REJECTED_TYPE -> "declined"
            CallLog.Calls.BLOCKED_TYPE -> "blocked"
            CallLog.Calls.INCOMING_TYPE, CallLog.Calls.ANSWERED_EXTERNALLY_TYPE -> "answered"
            null -> "unknown"
            else -> "missed" // MISSED_TYPE, voicemail, and vendor-specific types: keep the old behaviour
        }
        LinkManager.send("call-outcome") {
            put("outcome", outcome)
            put("number", row?.second ?: "")
        }
        return true
    }

    fun register(context: Context) {
        context.registerReceiver(receiver, IntentFilter(TelephonyManager.ACTION_PHONE_STATE_CHANGED))
    }

    fun unregister(context: Context) {
        runCatching { context.unregisterReceiver(receiver) }
        stopWatch()
    }

    @SuppressLint("MissingPermission")
    fun action(context: Context, action: String) {
        if (context.checkSelfPermission(Manifest.permission.ANSWER_PHONE_CALLS) != PackageManager.PERMISSION_GRANTED) {
            LinkManager.send("error") { put("feature", "calls"); put("message", "Allow phone-call permission in Conduit on your phone") }
            return
        }
        val telecom = context.getSystemService(TelecomManager::class.java)
        @Suppress("DEPRECATION")
        when (action) {
            "answer" -> telecom.acceptRingingCall()
            "decline", "end" -> telecom.endCall()
        }
    }
}
