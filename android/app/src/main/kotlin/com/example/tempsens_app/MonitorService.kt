package com.example.tempsens_app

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
import android.os.PowerManager

/**
 * Foreground service that keeps SafeDegrees' process (and so its Flutter code)
 * running while the app sits in Recents: the sensor keeps being polled, the
 * phone buzzer can ring and the widget stays live. It does no work itself.
 *
 * Swiping the app out of Recents ends Flutter, so the service posts a warning
 * that alarms are off and stops.
 */
class MonitorService : Service() {
    private var wakeLock: PowerManager.WakeLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        createChannels(this)
        val n = ongoing(this, intent?.getStringExtra(EXTRA_TEXT) ?: "")
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(ONGOING_ID, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
        } else {
            startForeground(ONGOING_ID, n)
        }
        running = true
        notifications(this).cancel(CLOSED_ID)
        // Polls keep running with the screen off. Released in onDestroy.
        if (wakeLock == null) {
            wakeLock = (getSystemService(POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "SafeDegrees:monitor")
                .apply {
                    setReferenceCounted(false)
                    acquire()
                }
        }
        // Without Flutter a restarted service could do nothing, so don't restart.
        return START_NOT_STICKY
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        closed(this)
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        running = false
        wakeLock?.release()
        wakeLock = null
        super.onDestroy()
    }

    companion object {
        private const val ONGOING_CHANNEL = "monitor"
        private const val CLOSED_CHANNEL = "closed"
        private const val ONGOING_ID = 7
        private const val CLOSED_ID = 8
        private const val EXTRA_TEXT = "text"

        @Volatile
        var running = false
            private set

        fun start(context: Context, text: String) {
            val intent = Intent(context, MonitorService::class.java).putExtra(EXTRA_TEXT, text)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        /** New text on the ongoing notification, e.g. "29.9 °C · Normal". */
        fun update(context: Context, text: String) {
            if (running) notifications(context).notify(ONGOING_ID, ongoing(context, text))
        }

        fun stop(context: Context) {
            context.stopService(Intent(context, MonitorService::class.java))
        }

        /** The app was closed while monitoring: warn, freeze the widget, stop. */
        fun closed(context: Context) {
            if (!running) return
            running = false
            createChannels(context)
            val text = "SafeDegrees was closed, so it can't ring when the water gets " +
                "too hot or too cold. Open it and leave it in your recent apps."
            notifications(context).notify(
                CLOSED_ID,
                builder(context, CLOSED_CHANNEL)
                    .setSmallIcon(R.drawable.ic_stat_safedegrees)
                    .setContentTitle("Temperature alarms are off")
                    .setContentText(text)
                    .setStyle(Notification.BigTextStyle().bigText(text))
                    .setContentIntent(openApp(context))
                    .setAutoCancel(true)
                    .setCategory(Notification.CATEGORY_STATUS)
                    .build(),
            )
            TempWidget.markStopped(context)
            stop(context)
        }

        private fun ongoing(context: Context, text: String): Notification =
            builder(context, ONGOING_CHANNEL)
                .setSmallIcon(R.drawable.ic_stat_safedegrees)
                .setContentTitle("Watching your water")
                .setContentText(text.ifEmpty { "Connecting to your sensor…" })
                .setContentIntent(openApp(context))
                .setOngoing(true)
                .setOnlyAlertOnce(true)
                .setShowWhen(false)
                .setCategory(Notification.CATEGORY_SERVICE)
                .apply {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) {
                        setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
                    }
                }
                .build()

        private fun createChannels(context: Context) {
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
            val nm = notifications(context)
            nm.createNotificationChannel(
                NotificationChannel(ONGOING_CHANNEL, "Live monitoring", NotificationManager.IMPORTANCE_LOW)
                    .apply {
                        description = "Shown while SafeDegrees watches the water in the background"
                        setShowBadge(false)
                    },
            )
            nm.createNotificationChannel(
                NotificationChannel(CLOSED_CHANNEL, "App closed", NotificationManager.IMPORTANCE_HIGH)
                    .apply { description = "Tells you when closing the app turned the alarms off" },
            )
        }

        @Suppress("DEPRECATION")
        private fun builder(context: Context, channel: String): Notification.Builder =
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                Notification.Builder(context, channel)
            } else {
                Notification.Builder(context)
            }

        private fun notifications(context: Context) =
            context.getSystemService(NOTIFICATION_SERVICE) as NotificationManager

        /** Brings the existing task forward (or starts the app), like the launcher. */
        fun openApp(context: Context): PendingIntent {
            val intent = context.packageManager.getLaunchIntentForPackage(context.packageName)
                ?: Intent(context, MainActivity::class.java)
            return PendingIntent.getActivity(
                context,
                0,
                intent,
                PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
            )
        }
    }
}
