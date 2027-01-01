package com.bastionmesh.notoryx_core

import android.app.ActivityManager
import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.IBinder

/**
 * Keeps the app's process alive while it holds a radio connection, so the
 * Bluetooth, USB or TCP link and message alerts keep working with the app
 * in the background. Shows one quiet, ongoing notification.
 */
class KeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val text = intent?.getStringExtra(EXTRA_TEXT) ?: lastText
        val notification = build(this, text)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
        starting = false
        running = true
        // Asked to stop before it was up. Android wants the notice shown first.
        if (owner == 0) stopSelf()
        return START_NOT_STICKY
    }

    /**
     * The app was swiped away. Android mostly tells the activity as well, see
     * [closed], but it doesn't have to. Another task of the app, as when a
     * link opened it a second time, isn't the one that holds the radio.
     */
    override fun onTaskRemoved(rootIntent: Intent?) {
        super.onTaskRemoved(rootIntent)
        if (owner != 0 && !hasTask(ownerTask)) stop(this)
    }

    private fun hasTask(id: Int): Boolean =
        (getSystemService(ACTIVITY_SERVICE) as ActivityManager).appTasks.any {
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                    it.taskInfo.taskId == id
                } else {
                    @Suppress("DEPRECATION")
                    it.taskInfo.id == id
                }
            } catch (e: IllegalArgumentException) {
                false // it went away meanwhile
            }
        }

    override fun onDestroy() {
        running = false
        super.onDestroy()
    }

    companion object {
        private const val CHANNEL_ID = "keep_alive"
        private const val NOTIFICATION_ID = 7001
        private const val EXTRA_TEXT = "text"

        @Volatile private var starting = false
        @Volatile private var running = false
        @Volatile private var lastText = ""

        // What Android's settings call this notice, in the app's language.
        private var channelName = "Radio connection"
        private var channelAbout = ""

        // Which activity's app part holds the radio. Zero once it has let go.
        @Volatile private var owner = 0
        @Volatile private var ownerTask = 0

        /** Starts the service, or just updates its text when it's running. */
        fun show(activity: MainActivity, text: String, name: String?, about: String?) {
            owner = System.identityHashCode(activity)
            ownerTask = activity.taskId
            name?.let { channelName = it }
            about?.let { channelAbout = it }
            show(activity as Context, text)
        }

        /**
         * The app part behind [activity] has ended, as when the app is swiped
         * away. Its radio link went with it, so the notice must not stay.
         */
        fun closed(activity: MainActivity) {
            if (owner == System.identityHashCode(activity)) stop(activity)
        }

        private fun show(context: Context, text: String) {
            lastText = text
            if (running) {
                // Restarting from the background is restricted on new
                // Android; updating the notification never is.
                manager(context).notify(NOTIFICATION_ID, build(context, text))
                return
            }
            val intent = Intent(context, KeepAliveService::class.java)
                .putExtra(EXTRA_TEXT, text)
            starting = true
            try {
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                    context.startForegroundService(intent)
                } else {
                    context.startService(intent)
                }
            } catch (e: Exception) {
                starting = false
                // Not allowed right now (app in the background): the
                // connection still works while Android lets the app run.
            }
        }

        fun stop(context: Context) {
            owner = 0
            // Stopping it before it has shown its notice makes Android end
            // the app. It stops itself once it is up.
            if (starting) return
            context.stopService(Intent(context, KeepAliveService::class.java))
            running = false
        }

        private fun manager(context: Context) =
            context.getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager

        private fun build(context: Context, text: String): Notification {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                manager(context).createNotificationChannel(
                    NotificationChannel(
                        CHANNEL_ID,
                        channelName,
                        NotificationManager.IMPORTANCE_LOW,
                    ).apply {
                        description = channelAbout
                        setShowBadge(false)
                    },
                )
            }
            val open = PendingIntent.getActivity(
                context,
                0,
                Intent(context, MainActivity::class.java)
                    .setFlags(Intent.FLAG_ACTIVITY_SINGLE_TOP),
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
            val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, CHANNEL_ID)
            } else {
                @Suppress("DEPRECATION")
                Notification.Builder(context)
            }
            return builder
                .setContentTitle("NOTORYX Independent")
                .setContentText(text)
                .setSmallIcon(R.drawable.ic_notification)
                .setContentIntent(open)
                .setOngoing(true)
                .setShowWhen(false)
                .build()
        }
    }
}
