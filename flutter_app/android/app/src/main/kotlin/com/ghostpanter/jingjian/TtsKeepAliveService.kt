package com.ghostpanter.jingjian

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
 * Keeps the process alive while Flutter TTS is speaking with the screen off
 * or the app in the background. Does not run TTS itself.
 */
class TtsKeepAliveService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                notifyFlutterStop()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            ACTION_UPDATE -> {
                val title = intent.getStringExtra(EXTRA_TITLE) ?: "静笺"
                val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
                nm.notify(NOTIF_ID, buildNotification(title))
                return START_STICKY
            }
            else -> {
                val title = intent?.getStringExtra(EXTRA_TITLE) ?: "静笺"
                ensureChannel()
                val notif = buildNotification(title)
                if (Build.VERSION.SDK_INT >= 29) {
                    startForeground(NOTIF_ID, notif, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PLAYBACK)
                } else {
                    @Suppress("DEPRECATION")
                    startForeground(NOTIF_ID, notif)
                }
                return START_STICKY
            }
        }
    }

    private fun ensureChannel() {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        val ch = NotificationChannel(CHANNEL_ID, "朗读", NotificationManager.IMPORTANCE_LOW).apply {
            description = "朗读进行中时显示，可从通知停止"
            setShowBadge(false)
        }
        nm.createNotificationChannel(ch)
    }

    private fun buildNotification(title: String): Notification {
        val launch = packageManager.getLaunchIntentForPackage(packageName)
        val open = if (launch != null) {
            PendingIntent.getActivity(
                this, 0, launch,
                PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
            )
        } else null
        val stopIntent = Intent(this, TtsKeepAliveService::class.java).setAction(ACTION_STOP)
        val stopPi = PendingIntent.getService(
            this, 1, stopIntent,
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE,
        )
        val body = if (title.isBlank()) "正在朗读" else "正在朗读 《$title》"
        val b = Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("静笺")
            .setContentText(body)
            .setSmallIcon(android.R.drawable.stat_sys_speakerphone)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setCategory(Notification.CATEGORY_TRANSPORT)
            .setVisibility(Notification.VISIBILITY_PUBLIC)
            .addAction(Notification.Action.Builder(null, "停止", stopPi).build())
        if (open != null) b.setContentIntent(open)
        return b.build()
    }

    private fun notifyFlutterStop() {
        try {
            TtsBridge.onStopFromNotification?.invoke()
        } catch (_: Throwable) {
        }
    }

    companion object {
        const val CHANNEL_ID = "jingjian_tts"
        const val NOTIF_ID = 1862
        const val ACTION_STOP = "com.ghostpanter.jingjian.TTS_STOP"
        const val ACTION_UPDATE = "com.ghostpanter.jingjian.TTS_UPDATE"
        const val EXTRA_TITLE = "title"

        fun start(ctx: Context, title: String) {
            val i = Intent(ctx, TtsKeepAliveService::class.java).putExtra(EXTRA_TITLE, title)
            ctx.startForegroundService(i)
        }

        fun update(ctx: Context, title: String) {
            val i = Intent(ctx, TtsKeepAliveService::class.java)
                .setAction(ACTION_UPDATE)
                .putExtra(EXTRA_TITLE, title)
            ctx.startService(i)
        }

        fun stop(ctx: Context) {
            ctx.stopService(Intent(ctx, TtsKeepAliveService::class.java))
        }
    }
}

object TtsBridge {
    @Volatile var onStopFromNotification: (() -> Unit)? = null
}
