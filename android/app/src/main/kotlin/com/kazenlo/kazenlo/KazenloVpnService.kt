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
import java.net.InetAddress
import android.os.ResultReceiver
import org.json.JSONObject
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

        @Volatile private var active: KazenloVpnService? = null
        fun started() = active != null
        fun connected() = active?.attached == true && CoreSession.snapshot() != null
        fun disconnect() { active?.stopVpn() }
        fun coreExited() { active?.stopVpn(killCore = true) }
    }

    private var attached = false
    private var lastError: String? = null
    private var activeSocketSpec: String? = null
    private var tunInterface: ParcelFileDescriptor? = null
    private var fdServer: LocalServerSocket? = null
    private val running = AtomicBoolean(false)
    private var acceptThread: Thread? = null

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent == null || intent.action != ACTION_START) {
            CoreSupervisor.worker.post { stopVpn(killCore = true) }
            return START_NOT_STICKY
        }
        active = this
        @Suppress("DEPRECATION")
        val reply = intent.getParcelableExtra<ResultReceiver>("reply")
        val mixedPort = intent.getIntExtra(EXTRA_MIXED_PORT, 17890)
        val apps = intent.getStringArrayListExtra(EXTRA_DISALLOWED_APPS) ?: arrayListOf()
        val appMode = intent.getStringExtra(EXTRA_APP_MODE) ?: "exclude"
        val mtu = intent.getIntExtra(EXTRA_MTU, 1400).coerceIn(1280, 9000)
        val bypassLan = intent.getBooleanExtra(EXTRA_BYPASS_LAN, true)
        val ipv6 = intent.getBooleanExtra(EXTRA_IPV6, false)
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

        CoreSupervisor.worker.post {
            val success = runCatching {
                check(active === this && CoreSession.snapshot() != null)
                lastError = null
                if (attached) CoreSupervisor.request("/tun/detach", JSONObject())
                startVpn(apps, appMode, mtu, bypassLan, ipv6)
                val sock = checkNotNull(activeSocketSpec)
                val payload = JSONObject().put("sock", sock).put("mtu", mtu).put("ipv6", ipv6)
                check(CoreSupervisor.request("/tun/attach", payload).getBoolean("enabled"))
                attached = true
            }.isSuccess
            if (!success && active === this) stopVpn(killCore = true)
            reply?.send(if (success) 1 else 0, android.os.Bundle().apply {
                putString("error", lastError ?: "内核未能接管 VPN 通道。")
            })
        }
        return START_NOT_STICKY
    }

    private fun startVpn(
        apps: List<String>, appMode: String, mtu: Int, bypassLan: Boolean, ipv6: Boolean
    ) {
        stopVpnInternal()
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
                lastError = "无法配置 IPv6 路由。"
                return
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
            return
        }

        tunInterface = pfd
        fdServer = server
        running.set(true)
        activeSocketSpec = "@$sockName"

        acceptThread = Thread({
            while (running.get()) {
                val client = try {
                    server.accept()
                } catch (_: Exception) {
                    break
                }
                try {
                    val peer = client.peerCredentials
                    if (peer.uid != Process.myUid() || !CoreSession.owns(peer.pid)) continue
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
        attached = false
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

    private fun stopVpn(killCore: Boolean = false) {
        val detachFailed = attached && !killCore && runCatching {
            CoreSupervisor.request("/tun/detach", JSONObject())
        }.isFailure
        stopVpnInternal()
        if (killCore || detachFailed) CoreSupervisor.stop()
        if (active === this) active = null
        stopForeground(STOP_FOREGROUND_REMOVE)
        stopSelf()
    }

    override fun onTaskRemoved(rootIntent: Intent?) {
        CoreSupervisor.worker.post { if (active === this && !attached) stopVpn(true) }
        super.onTaskRemoved(rootIntent)
    }

    override fun onRevoke() {
        CoreSupervisor.worker.post { if (active === this) stopVpn(true) }
    }

    override fun onDestroy() {
        CoreSupervisor.worker.post {
            if (active === this) {
                active = null
                CoreSupervisor.stop()
            }
            stopVpnInternal()
        }
        super.onDestroy()
    }
}
