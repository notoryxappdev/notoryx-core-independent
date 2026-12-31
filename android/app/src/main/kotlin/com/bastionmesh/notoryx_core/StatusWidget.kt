package com.bastionmesh.notoryx_core

import android.app.PendingIntent
import android.appwidget.AppWidgetManager
import android.appwidget.AppWidgetProvider
import android.content.ComponentName
import android.content.Context
import android.content.Intent
import android.content.SharedPreferences
import android.view.View
import android.widget.RemoteViews

/**
 * Home-screen widget: connection status, battery and unread count, and
 * shortcuts into Safety. Never the text of a message.
 */
class StatusWidget : AppWidgetProvider() {
    // Also comes every half hour by itself. If the app isn't running by then,
    // the widget says so instead of showing an old state.
    override fun onUpdate(context: Context, manager: AppWidgetManager, ids: IntArray) {
        render(context, manager, ids)
    }

    companion object {
        const val ACTION_OPEN_SAFETY = "com.bastionmesh.notoryx_core.OPEN_SAFETY"
        private const val PREFS = "notoryx_status_widget"
        private val TEXTS = listOf(
            "status", "detail", "name", "state", "counts", "updated", "checkIn", "sos", "closed",
        )

        // Which activity's app part sent the last update. Zero in a new
        // process, and once that activity is gone: nothing is known then.
        private var owner = 0

        val running: Boolean get() = owner != 0

        fun update(activity: MainActivity, args: Map<String, Any?>) {
            owner = System.identityHashCode(activity)
            val edit = prefs(activity).edit()
            for (key in TEXTS) edit.putString(key, args[key] as? String ?: "")
            edit.putBoolean("connected", args["connected"] == true)
            edit.apply()
            renderAll(activity)
        }

        /** The app part behind [activity] has ended. */
        fun closed(activity: MainActivity) {
            if (owner != System.identityHashCode(activity)) return
            owner = 0
            renderAll(activity)
        }

        fun prefs(context: Context): SharedPreferences =
            context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)

        /** What to say while the app isn't running. */
        fun closedText(context: Context): String = text(context, "closed", "Open the app")

        private fun text(context: Context, key: String, fallback: String): String {
            val kept = prefs(context).getString(key, null)
            return if (kept.isNullOrEmpty()) fallback else kept
        }

        private fun renderAll(context: Context) {
            val manager = AppWidgetManager.getInstance(context)
            val ids = manager.getAppWidgetIds(ComponentName(context, StatusWidget::class.java))
            render(context, manager, ids)
        }

        private fun render(context: Context, manager: AppWidgetManager, ids: IntArray) {
            val views = RemoteViews(context.packageName, R.layout.status_widget)
            val status = if (running) text(context, "status", "") else closedText(context)
            val counts = if (running) text(context, "counts", "") else ""
            // The time stays, so it can be seen when the app was last there.
            val detail = listOf(
                text(context, "updated", ""),
                if (running) text(context, "detail", "") else "",
            ).filter { it.isNotEmpty() }.joinToString(" · ")
            views.setTextViewText(R.id.widget_status, status)
            views.setTextViewText(R.id.widget_counts, counts)
            views.setViewVisibility(
                R.id.widget_counts,
                if (counts.isEmpty()) View.GONE else View.VISIBLE,
            )
            views.setTextViewText(R.id.widget_detail, detail)
            views.setTextViewText(R.id.widget_check_in, text(context, "checkIn", "Check in"))
            views.setTextViewText(R.id.widget_sos, text(context, "sos", "SOS"))
            views.setOnClickPendingIntent(R.id.widget_root, launch(context, null, 0))
            // Both only open the Safety screen. Sending an SOS always takes
            // the deliberate hold there, so a pocket can't send one.
            val safety = launch(context, ACTION_OPEN_SAFETY, 1)
            views.setOnClickPendingIntent(R.id.widget_sos, safety)
            views.setOnClickPendingIntent(R.id.widget_check_in, safety)
            manager.updateAppWidget(ids, views)
        }

        fun launch(context: Context, action: String?, code: Int): PendingIntent =
            PendingIntent.getActivity(
                context,
                code,
                launchIntent(context, action),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )

        fun launchIntent(context: Context, action: String?): Intent =
            Intent(context, MainActivity::class.java)
                .setAction(action ?: Intent.ACTION_MAIN)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_SINGLE_TOP)
    }
}
