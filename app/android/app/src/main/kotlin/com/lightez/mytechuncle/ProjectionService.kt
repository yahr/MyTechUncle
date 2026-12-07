package com.lightez.mytechuncle

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.Service
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.IBinder

// 화면을 고객에게 보여 주는 동안만 떠 있는 포그라운드 서비스(안드로이드 10+ 는 화면 녹화(MediaProjection)가 이 서비스 안에서만 허용돼요)
class ProjectionService : Service() {
    override fun onBind(intent: Intent?): IBinder? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        val nm = getSystemService(NOTIFICATION_SERVICE) as NotificationManager
        nm.createNotificationChannel(NotificationChannel("lightcall_share", "화면 보여주기", NotificationManager.IMPORTANCE_LOW))
        val n = Notification.Builder(this, "lightcall_share")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setContentTitle("기술고문 노트")
            .setContentText("고객에게 화면을 보여 주는 중")
            .setOngoing(true)
            .build()
        startForeground(257, n, ServiceInfo.FOREGROUND_SERVICE_TYPE_MEDIA_PROJECTION)
        return START_NOT_STICKY
    }
}
