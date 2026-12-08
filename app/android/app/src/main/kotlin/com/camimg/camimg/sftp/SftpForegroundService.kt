package com.camimg.camimg.sftp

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
import com.camimg.camimg.MainActivity

/**
 * 前台服务：让 SFTP 服务器在切后台 / 锁屏时持续运行。
 *
 * 服务器本体由 [SftpController] 单例管理；本服务只负责：
 * 1. 显示常驻通知（提示用户服务器正在接收，点击回到 App）
 * 2. 提升进程优先级，防止切后台/锁屏被系统杀死
 */
class SftpForegroundService : Service() {

    companion object {
        const val CHANNEL_ID = "sftp_server"
        const val NOTIFICATION_ID = 1001
        const val ACTION_START = "com.camimg.camimg.action.START_SFTP"
        const val ACTION_STOP = "com.camimg.camimg.action.STOP_SFTP"
    }

    override fun onCreate() {
        super.onCreate()
        createNotificationChannel()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        when (intent?.action) {
            ACTION_STOP -> {
                SftpController.stop()
                stopForeground(STOP_FOREGROUND_REMOVE)
                stopSelf()
                return START_NOT_STICKY
            }
            else -> {
                // ACTION_START（或空）：进入前台，显示通知
                startAsForeground()
            }
        }
        return START_NOT_STICKY
    }

    override fun onBind(intent: Intent?): IBinder? = null

    private fun startAsForeground() {
        val notification = buildNotification()
        if (Build.VERSION.SDK_INT >= 34) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }
    }

    private fun buildNotification(): Notification {
        val contentIntent = PendingIntent.getActivity(
            this,
            0,
            Intent(this, MainActivity::class.java),
            PendingIntent.FLAG_IMMUTABLE
        )
        val text = "接收中 · ${SftpController.wifiIpAddress()}:${SftpController.port}"
        return Notification.Builder(this, CHANNEL_ID)
            .setContentTitle("CamImg 正在接收照片")
            .setContentText(text)
            .setSmallIcon(android.R.drawable.stat_sys_download_done)
            .setOngoing(true)
            .setContentIntent(contentIntent)
            .build()
    }

    private fun createNotificationChannel() {
        val channel = NotificationChannel(
            CHANNEL_ID,
            "照片接收服务",
            NotificationManager.IMPORTANCE_LOW
        ).apply {
            description = "保持 SFTP 服务器运行以接收相机传来的照片"
        }
        val manager = getSystemService(Context.NOTIFICATION_SERVICE) as NotificationManager
        manager.createNotificationChannel(channel)
    }
}
