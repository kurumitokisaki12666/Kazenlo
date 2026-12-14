package com.kazenlo.kazenlo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.LocalServerSocket
import android.net.ProxyInfo
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import java.util.concurrent.atomic.AtomicBoolean

class KazenloVpnService : VpnService() {
    companion object {
        const val ACTION_START = "com.kazenlo.kazenlo.VPN_START"
        const val ACTION_STOP = "com.kazenlo.kazenlo.VPN_STOP"
        const val EXTRA_MIXED_PORT = "mixed_port"
        const val EXTRA_DISALLOWED_APPS = "disallowed_apps"
        const val TUN_FD_SOCKET_NAME = "kazenlo_tun_fd"
        private const val CHANNEL_ID = "kazenlo_vpn"
        private const val NOTIFICATION_ID = 1001

        @Volatile
        var isRunning: Boolean = false
            private set
    }

    private var tunInterface: ParcelFileDescriptor? = null
    private var fdServer: LocalServerSocket? = null
    private val running = AtomicBoolean(false)
    private var acceptThread: Thread? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_STOP) {
            stopVpn()
            return START_NOT_STICKY
        }
        val mixedPort = intent?.getIntExtra(EXTRA_MIXED_PORT, 7890) ?: 7890
        val disallowedApps = intent?.getStringArrayListExtra(EXTRA_DISALLOWED_APPS) ?: arrayListOf()
        startVpn(mixedPort, disallowedApps)
        return START_STICKY
    }

    private fun startVpn(mixedPort: Int, disallowedApps: List<String>) {
        stopVpnInternal()
        ensureNotificationChannel()
        val notification = buildNotification(mixedPort)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.UPSIDE_DOWN_CAKE) {
            startForeground(
                NOTIFICATION_ID,
                notification,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_SPECIAL_USE,
            )
        } else {
            startForeground(NOTIFICATION_ID, notification)
        }

        val builder = Builder()
            .setSession("Kazenlo")
            .setMtu(1500)
            .addAddress("198.18.0.2", 30)
            .addRoute("0.0.0.0", 0)
            .addDnsServer("198.18.0.1")
            .addDnsServer("223.5.5.5")

        try {
            // Exclude Kazenlo and its child libavenroute.so process from VPN routing to prevent loops
            builder.addDisallowedApplication(packageName)
        } catch (_: Exception) {
        }
        for (pkg in disallowedApps) {
            if (pkg.isNotBlank() && pkg != packageName) {
                try {
                    builder.addDisallowedApplication(pkg)
                } catch (_: Exception) {
                }
            }
        }

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q && mixedPort > 0) {
            builder.setHttpProxy(ProxyInfo.buildDirectProxy("127.0.0.1", mixedPort))
        }

        val pfd = builder.establish()
        if (pfd == null) {
            stopSelf()
            return
        }

        tunInterface = pfd
        running.set(true)
        isRunning = true

        // Serve the live TUN fd to libavenroute.so over abstract Unix socket (@kazenlo_tun_fd) via SCM_RIGHTS
        try {
            val server = LocalServerSocket(TUN_FD_SOCKET_NAME)
            fdServer = server
            acceptThread = Thread({
                while (running.get()) {
                    val client = try {
                        server.accept()
                    } catch (_: Exception) {
                        break
                    }
                    try {
                        client.setFileDescriptorsForSend(arrayOf(pfd.fileDescriptor))
                        client.outputStream.write(byteArrayOf(0x42))
                        client.outputStream.flush()
                    } catch (_: Exception) {
                    } finally {
                        try {
                            client.close()
                        } catch (_: Exception) {
                        }
                    }
                }
            }, "kazenlo-tun-fd-server").apply {
                isDaemon = true
                start()
            }
        } catch (_: Exception) {
        }
    }

    private fun ensureNotificationChannel() {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            val mgr = getSystemService(NotificationManager::class.java)
            val channel = NotificationChannel(
                CHANNEL_ID,
                "Kazenlo VPN",
                NotificationManager.IMPORTANCE_LOW,
            )
            mgr.createNotificationChannel(channel)
        }
    }

    private fun buildNotification(mixedPort: Int): Notification {
        val openIntent = Intent(this, MainActivity::class.java)
        val openPending = PendingIntent.getActivity(
            this,
            0,
            openIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val stopIntent = Intent(this, KazenloVpnService::class.java).apply {
            action = ACTION_STOP
        }
        val stopPending = PendingIntent.getService(
            this,
            1,
            stopIntent,
            PendingIntent.FLAG_IMMUTABLE or PendingIntent.FLAG_UPDATE_CURRENT,
        )
        val builder = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            Notification.Builder(this, CHANNEL_ID)
        } else {
            @Suppress("DEPRECATION")
            Notification.Builder(this)
        }
        return builder
            .setContentTitle("Kazenlo L3 TUN VPN 运行中")
            .setContentText("AvenRoute v0.3.4 · 127.0.0.1:$mixedPort")
            .setSmallIcon(R.mipmap.ic_launcher)
            .setOngoing(true)
            .setContentIntent(openPending)
            .addAction(
                Notification.Action.Builder(null, "断开", stopPending).build(),
            )
            .build()
    }

    private fun stopVpnInternal() {
        running.set(false)
        isRunning = false
        try {
            fdServer?.close()
        } catch (_: Exception) {
        }
        fdServer = null
        try {
            tunInterface?.close()
        } catch (_: Exception) {
        }
        tunInterface = null
        acceptThread = null
    }

    private fun stopVpn() {
        stopVpnInternal()
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onRevoke() {
        stopVpn()
        super.onRevoke()
    }

    override fun onDestroy() {
        stopVpnInternal()
        super.onDestroy()
    }
}
