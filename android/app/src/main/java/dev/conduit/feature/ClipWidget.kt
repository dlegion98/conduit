package dev.conduit.feature

import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.widget.RemoteViews
import dev.conduit.R
import dev.conduit.net.LinkManager
import dev.conduit.ui.ClipboardActivity
import dev.conduit.ui.MainActivity

/**
 * 1x1 home-screen widget: tap to send the phone's clipboard to the Mac. Like [LinkWidget] it has
 * no update period; [LinkWidget.observe] redraws it when the link goes up or down.
 */
class ClipWidget : AppWidgetProvider() {
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        val views = views(context, LinkManager.state.value.connected)
        ids.forEach { manager.updateAppWidget(it, views) }
    }

    companion object {
        fun refresh(context: Context, manager: AppWidgetManager, connected: Boolean) {
            val ids = runCatching { manager.getAppWidgetIds(ComponentName(context, ClipWidget::class.java)) }.getOrNull()
            if (ids == null || ids.isEmpty()) return
            val views = views(context, connected)
            ids.forEach { runCatching { manager.updateAppWidget(it, views) } }
        }

        fun views(context: Context, connected: Boolean): RemoteViews {
            val v = RemoteViews(context.packageName, R.layout.widget_clip)
            val color = context.getColor(if (connected) R.color.widget_text else R.color.widget_off)
            v.setInt(R.id.wc_icon, "setColorFilter", color)
            v.setTextColor(R.id.wc_label, color)
            v.setTextViewText(R.id.wc_label, if (connected) "To Mac" else "Offline")
            v.setInt(R.id.wc_dot, "setColorFilter", context.getColor(if (connected) R.color.widget_ok else R.color.widget_off))
            // Offline, a tap opens the app (which also retries the connection), like the big widget.
            val action = if (connected) LinkWidget.activity(context, 21, Intent(context, ClipboardActivity::class.java))
            else LinkWidget.activity(context, 20, Intent(context, MainActivity::class.java))
            v.setOnClickPendingIntent(R.id.wc_root, action)
            return v
        }
    }
}
