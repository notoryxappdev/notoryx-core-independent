package com.bastionmesh.notoryx_core

import android.app.AlarmManager
import android.app.PendingIntent
import android.content.BroadcastReceiver
import android.content.Context
import android.content.Intent
import android.content.IntentFilter
import android.net.Uri
import android.os.Build
import android.os.PowerManager
import android.provider.Settings
import androidx.core.content.ContextCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel

/**
 * Keeps the processor running for a moment, or has the phone wake up at a
 * given time, for what the app must send while the screen is off. Nothing of
 * it shows: no notice, no sound, and no alarm clock in the status bar.
 *
 * Only the running app listens for the alarm. It doesn't start an app that
 * was closed, which couldn't reach the radio anyway.
 */
object StayAwake {
    private const val ACTION_DUE = "com.bastionmesh.notoryx_core.DUE"
    private const val TAG = "notoryx:radio"

    // However long it is asked for, the phone may sleep again after this.
    private const val LONGEST_MS = 5 * 60_000L

    // Enough for the app to take over after the alarm.
    private const val AFTER_ALARM_MS = 30_000L

    // One for each engine that runs, and each is told.
    private val channels = mutableMapOf<BinaryMessenger, MethodChannel>()
    private var lock: PowerManager.WakeLock? = null
    private var receiver: BroadcastReceiver? = null

    fun register(context: Context, messenger: BinaryMessenger) {
        val app = context.applicationContext
        val made = MethodChannel(messenger, "notoryx/awake")
        channels[messenger] = made
        made.setMethodCallHandler { call, result ->
            val value = (call.arguments as? Number)?.toLong() ?: 0L
            when (call.method) {
                "hold" -> {
                    hold(app, value)
                    result.success(null)
                }
                "wakeAt" -> {
                    wakeAt(app, value)
                    result.success(null)
                }
                // Null before Android 12, where it always is.
                "onTime" -> result.success(
                    if (Build.VERSION.SDK_INT < 31) null else alarms(app).canScheduleExactAlarms(),
                )
                "askOnTime" -> {
                    askOnTime(app)
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        if (receiver != null) return
        val listener = object : BroadcastReceiver() {
            override fun onReceive(context: Context, intent: Intent) {
                hold(app, AFTER_ALARM_MS)
                channels.values.toList().forEach { it.invokeMethod("due", null) }
            }
        }
        ContextCompat.registerReceiver(
            app,
            listener,
            IntentFilter(ACTION_DUE),
            ContextCompat.RECEIVER_NOT_EXPORTED,
        )
        receiver = listener
    }

    /** The engine of [messenger] is going, and can't be told any more. */
    fun unregister(messenger: BinaryMessenger) {
        channels.remove(messenger)?.setMethodCallHandler(null)
    }

    private fun alarms(app: Context) =
        app.getSystemService(Context.ALARM_SERVICE) as AlarmManager

    private fun askOnTime(app: Context) {
        if (Build.VERSION.SDK_INT < 31) return
        try {
            app.startActivity(
                Intent(
                    Settings.ACTION_REQUEST_SCHEDULE_EXACT_ALARM,
                    Uri.parse("package:${app.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
            )
        } catch (e: RuntimeException) {
            // This phone has no such page.
        }
    }

    private fun hold(app: Context, ms: Long) {
        try {
            val held = lock ?: (app.getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, TAG)
                .apply { setReferenceCounted(false) }
                .also { lock = it }
            if (ms > 0) {
                held.acquire(minOf(ms, LONGEST_MS))
            } else if (held.isHeld) {
                held.release()
            }
        } catch (e: RuntimeException) {
            // The timers still run while the phone is awake.
        }
    }

    private fun wakeAt(app: Context, at: Long) {
        try {
            val alarms = alarms(app)
            val due = PendingIntent.getBroadcast(
                app,
                0,
                Intent(ACTION_DUE).setPackage(app.packageName),
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
            if (at <= 0) {
                alarms.cancel(due)
            } else if (Build.VERSION.SDK_INT < 31 || alarms.canScheduleExactAlarms()) {
                alarms.setExactAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, due)
            } else {
                // Android may run this nine minutes late or more.
                alarms.setAndAllowWhileIdle(AlarmManager.RTC_WAKEUP, at, due)
            }
        } catch (e: RuntimeException) {
            // As above.
        }
    }
}
