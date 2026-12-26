package com.ct921.topview

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.wifi.WifiManager
import android.os.Build
import android.os.IBinder
import android.os.PowerManager
import android.util.Log

/**
 * TOP: topview goes on behind another app (Google Maps), or with the screen off: the reminders are still heard.
 * Without it Android stops an app a few seconds after it's left, its connection and all, and from Android 17 on it doesn't
 * play a sound of an app behind another either.
 *
 * From when the app is left (MainActivity.onPause) until it's back, if the app asked for it (lib/app.dart). A notification
 * says so while it runs, with a button that stops it. The idea and the type are herizon1054's opview's
 * (OpviewKeepAliveService.kt). connectedDevice: the device, over the network; it needs one of a few network permissions, and
 * topview has CHANGE_WIFI_MULTICAST_STATE for finding the device already.
 */
class ReminderService : Service() {
    companion object {
        private const val TAG = "topview"
        private const val CHANNEL = "background"
        private const val NOTIFICATION = 1
        private const val ACTION_STOP = "com.ct921.topview.STOP_BACKGROUND"
        private const val LONGEST = 6L * 60 * 60 * 1000 // ms the phone is kept awake: the app ends it long before

        private var wanted = false
        private var running: ReminderService? = null // once it's in the foreground: Android ends an app whose service isn't by then
        private var texts: Map<String, String> = emptyMap()

        /** it ended, or didn't start, and not by stop() */
        var onEnded: (() -> Unit)? = null

        /** whether its notification shows. Android runs it without one just as well: with the notifications of the app or of this kind turned
         *  off, or not allowed (Android 13 on), nothing on the screen would say that it does */
        fun isSeen(context: Context): Boolean {
            val manager = context.getSystemService(NotificationManager::class.java)
            if (!manager.areNotificationsEnabled()) return false
            if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return true
            val channel = manager.getNotificationChannel(CHANNEL) // null: it hasn't run yet
            return channel == null || channel.importance != NotificationManager.IMPORTANCE_NONE
        }

        /** [texts]: the notification's, in the app's language. False: Android didn't let it */
        fun start(context: Context, texts: Map<String, String>): Boolean {
            this.texts = texts
            wanted = true
            return try {
                val intent = Intent(context, ReminderService::class.java)
                if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) context.startForegroundService(intent) else context.startService(intent)
                true
            } catch (e: Exception) {
                Log.w(TAG, "background", e)
                wanted = false
                false
            }
        }

        fun stop() {
            wanted = false
            running?.end()
        }
    }

    private var asked = false // to end, by the app
    private var wake: PowerManager.WakeLock? = null
    private var wifi: WifiManager.WifiLock? = null

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopSelf()
            return START_NOT_STICKY
        }
        try {
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                startForeground(NOTIFICATION, notification(), ServiceInfo.FOREGROUND_SERVICE_TYPE_CONNECTED_DEVICE)
            } else {
                startForeground(NOTIFICATION, notification())
            }
        } catch (e: Exception) {
            Log.w(TAG, "background", e)
            stopSelf()
            return START_NOT_STICKY
        }
        running = this
        if (wanted) keepAwake() else end() // the app was back before it got here
        return START_NOT_STICKY
    }

    private fun end() {
        asked = true
        stopSelf()
    }

    /** topview swiped away */
    override fun onTaskRemoved(rootIntent: Intent?) {
        stopSelf()
        super.onTaskRemoved(rootIntent)
    }

    override fun onDestroy() {
        if (running === this) running = null
        wake?.let { if (it.isHeld) it.release() }
        wifi?.let { if (it.isHeld) it.release() }
        if (!asked) onEnded?.invoke()
        super.onDestroy()
    }

    /** the processor and the Wi-Fi, with the screen off */
    private fun keepAwake() {
        if (wake != null) return
        try {
            wake = (getSystemService(Context.POWER_SERVICE) as PowerManager)
                .newWakeLock(PowerManager.PARTIAL_WAKE_LOCK, "topview:reminders")
                .apply {
                    setReferenceCounted(false)
                    acquire(LONGEST)
                }
            @Suppress("DEPRECATION")
            wifi = (applicationContext.getSystemService(Context.WIFI_SERVICE) as WifiManager)
                .createWifiLock(WifiManager.WIFI_MODE_FULL_HIGH_PERF, "topview:reminders")
                .apply {
                    setReferenceCounted(false)
                    acquire()
                }
        } catch (e: Exception) {
            Log.w(TAG, "background", e) // it works without, with the screen on
        }
    }

    private fun notification(): Notification {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val channel = NotificationChannel(CHANNEL, texts["channel"] ?: "topview", NotificationManager.IMPORTANCE_LOW)
            channel.setShowBadge(false)
            getSystemService(NotificationManager::class.java).createNotificationChannel(channel)
        }
        val open = PendingIntent.getActivity(
            this, 0,
            Intent(this, MainActivity::class.java)
                .addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP or Intent.FLAG_ACTIVITY_SINGLE_TOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val stop = PendingIntent.getService(
            this, 1,
            Intent(this, ReminderService::class.java).setAction(ACTION_STOP),
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        @Suppress("DEPRECATION")
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) Notification.Builder(this, CHANNEL) else Notification.Builder(this)
        builder
            .setSmallIcon(R.drawable.ic_reminders)
            .setContentTitle(texts["title"] ?: "topview")
            .setContentText(texts["text"] ?: "")
            .setContentIntent(open)
            .setOngoing(true)
            .setShowWhen(false)
            .addAction(Notification.Action.Builder(null, texts["stop"] ?: "Stop", stop).build())
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.S) builder.setForegroundServiceBehavior(Notification.FOREGROUND_SERVICE_IMMEDIATE)
        return builder.build()
    }
}
