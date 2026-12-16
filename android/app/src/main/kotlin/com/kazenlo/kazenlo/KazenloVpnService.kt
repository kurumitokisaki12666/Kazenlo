package com.kazenlo.kazenlo

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.content.Intent
import android.content.pm.ServiceInfo
import android.net.IpPrefix
import android.net.LocalServerSocket
import android.net.VpnService
import android.os.Build
import android.os.ParcelFileDescriptor
import android.os.Process
import java.io.File
import java.net.InetAddress
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class KazenloVpnService : VpnService() {
    companion object {
        const val ACTION_START = "com.kazenlo.kazenlo.VPN_START"
        const val ACTION_STOP = "com.kazenlo.kazenlo.VPN_STOP"
        const val EXTRA_MIXED_PORT = "mixed_port"
        const val EXTRA_DISALLOWED_APPS = "disallowed_apps"
        const val EXTRA_APP_MODE = "app_mode" // "exclude" | "include"
        const val EXTRA_MTU = "mtu"
        const val EXTRA_BYPASS_LAN = "bypass_lan"
        const val EXTRA_IPV6 = "ipv6"
        private const val CHANNEL_ID = "kazenlo_vpn"
        private const val NOTIFICATION_ID = 1001

        private val sessionSeq = AtomicInteger(0)

        @Volatile
        var isRunning: Boolean = false
            private set

        @Volatile
        var activeSocketSpec: String? = null
            private set

        @Volatile
        var lastError: String? = null
            private set

        @Volatile
        private var startLatch: CountDownLatch? = null

        @Volatile
        private var activeInstance: KazenloVpnService? = null

        fun killOrphanCore(filesDir: File) {
            try {
                val pidFile = File(filesDir, "core.pid")
                if (pidFile.exists()) {
                    val corePid = pidFile.readText().trim().toIntOrNull()
                    if (corePid != null && corePid > 1 && corePid != Process.myPid()) {
                        try {
                            Process.sendSignal(corePid, 15) // SIGTERM
                        } catch (_: Exception) {
                        }
                        try {
                            Thread.sleep(140)
                        } catch (_: Exception) {
                        }
                        try {
                            Process.sendSignal(corePid, 9) // SIGKILL fallback
                        } catch (_: Exception) {
                        }
                    }
                    pidFile.delete()
                }
                val sessionFile = File(filesDir, "core_session.json")
                if (sessionFile.exists()) {
                    sessionFile.delete()
                }
            } catch (_: Exception) {
            }
        }

        fun stopActiveSynchronously() {
            val inst = activeInstance
            if (inst != null) {
                inst.stopVpn()
            } else {
                isRunning = false
                activeSocketSpec = null
            }
        }

        fun prepareStartLatch(): CountDownLatch {
            val latch = CountDownLatch(1)
            lastError = null
            startLatch = latch
            return latch
        }

        fun awaitStart(latch: CountDownLatch, timeoutMs: Long = 5000): String? {
            latch.await(timeoutMs, TimeUnit.MILLISECONDS)
            return if (isRunning) activeSocketSpec else null
        }
    }

    private var tunInterface: ParcelFileDescriptor? = null
    private var fdServer: LocalServerSocket? = null
    private val running = AtomicBoolean(false)
    private var acceptThread: Thread? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null || intent.action == ACTION_STOP) {
            stopVpn(killCore = intent?.action == ACTION_STOP)
            return START_NOT_STICKY
        }
        activeInstance = this
        val mixedPort = intent.getIntExtra(EXTRA_MIXED_PORT, 17890)
        val apps = intent.getStringArrayListExtra(EXTRA_DISALLOWED_APPS) ?: arrayListOf()
        val appMode = intent.getStringExtra(EXTRA_APP_MODE) ?: "exclude"
        val mtu = intent.getIntExtra(EXTRA_MTU, 1500).coerceIn(1280, 9000)
        val bypassLan = intent.getBooleanExtra(EXTRA_BYPASS_LAN, true)
        val ipv6 = intent.getBooleanExtra(EXTRA_IPV6, false)
        startVpn(mixedPort, apps, appMode, mtu, bypassLan, ipv6)
        return START_NOT_STICKY
    }

    private fun startVpn(
        mixedPort: Int,
        apps: List<String>,
        appMode: String,
        mtu: Int,
        bypassLan: Boolean,
        ipv6: Boolean,
    ) {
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
            .setMtu(mtu)
            .addAddress("198.19.254.2", 30)
            .addRoute("0.0.0.0", 0)
            .addDnsServer("198.19.254.1")
            .addDnsServer("223.5.5.5")

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            builder.setMetered(false)
        }

        if (bypassLan && Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            val lanCidrs = listOf(
                Pair("10.0.0.0", 8),
                Pair("127.0.0.0", 8),
                Pair("169.254.0.0", 16),
                Pair("172.16.0.0", 12),
                Pair("192.168.0.0", 16),
                Pair("224.0.0.0", 4),
            )
            for ((ip, prefix) in lanCidrs) {
                try {
                    builder.excludeRoute(IpPrefix(InetAddress.getByName(ip), prefix))
                } catch (_: Exception) {
                }
            }
        }

        if (ipv6) {
            try {
                builder.addAddress("fd00:a7e0:726f::2", 126)
                builder.addRoute("::", 0)
                builder.addDnsServer("fd00:a7e0:726f::1")
            } catch (_: Exception) {
            }
        }

        // Per-app routing: always exclude Kazenlo itself to avoid proxy loop
        if (appMode == "include" && apps.isNotEmpty()) {
            for (pkg in apps) {
                if (pkg.isNotBlank() && pkg != packageName) {
                    try {
                        builder.addAllowedApplication(pkg)
                    } catch (_: Exception) {
                    }
                }
            }
        } else {
            try {
                builder.addDisallowedApplication(packageName)
            } catch (_: Exception) {
            }
            for (pkg in apps) {
                if (pkg.isNotBlank() && pkg != packageName) {
                    try {
                        builder.addDisallowedApplication(pkg)
                    } catch (_: Exception) {
                    }
                }
            }
        }

        // Do NOT call builder.setHttpProxy(): AvenRoute's L3 TUN already captures
        // all TCP/UDP/DNS traffic natively, and setHttpProxy on MIUI/HyperOS/Android 10+
        // can linger or conflict with other proxy clients after disconnect.

        val pfd = try {
            builder.establish()
        } catch (e: Exception) {
            lastError = "建立 Android VPN 网卡失败：${e.message}"
            null
        }
        if (pfd == null) {
            if (lastError == null) lastError = "Android 系统拒绝建立 VPN 通道。"
            startLatch?.countDown()
            stopSelf()
            return
        }

        // Bind a UNIQUE abstract Unix socket per session so it can NEVER collide
        // with a previously closing LocalServerSocket.
        val sockName = "kazenlo_tun_${System.currentTimeMillis()}_${sessionSeq.incrementAndGet()}"
        val server = try {
            LocalServerSocket(sockName)
        } catch (e: Exception) {
            lastError = "TUN 通道套接字绑定失败：${e.message}"
            try {
                pfd.close()
            } catch (_: Exception) {
            }
            startLatch?.countDown()
            stopSelf()
            return
        }

        tunInterface = pfd
        fdServer = server
        running.set(true)
        activeSocketSpec = "@$sockName"
        isRunning = true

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

        // Notify Dart ONLY AFTER both TUN fd and LocalServerSocket are live!
        startLatch?.countDown()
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
            .setContentText("AvenRoute 原生内核 · 127.0.0.1:$mixedPort")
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
        activeSocketSpec = null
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

    private fun killCoreProcessFromPidFile() {
        killOrphanCore(filesDir)
    }

    private fun stopVpn(killCore: Boolean = false) {
        stopVpnInternal()
        if (killCore) {
            killCoreProcessFromPidFile()
        }
        if (activeInstance === this) {
            activeInstance = null
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            stopForeground(STOP_FOREGROUND_REMOVE)
        } else {
            @Suppress("DEPRECATION")
            stopForeground(true)
        }
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        // If user swipes Kazenlo away while VPN is not actively running,
        // clean up any background libavenroute.so so zero ports linger.
        if (!isRunning) {
            killCoreProcessFromPidFile()
            stopSelf()
        }
        super.onTaskRemoved(rootIntent)
    }

    override fun onRevoke() {
        // Another VPN app (e.g. FlClash) took over: immediately release TUN AND
        // forcefully stop libavenroute.so so zero sockets or DNS ports linger.
        stopVpn(killCore = true)
        super.onRevoke()
    }

    override fun onDestroy() {
        stopVpnInternal()
        if (activeInstance === this) {
            activeInstance = null
        }
        super.onDestroy()
    }
}
