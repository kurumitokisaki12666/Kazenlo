package com.kazenlo.kazenlo

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.graphics.Color
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.os.Bundle
import android.provider.OpenableColumns
import androidx.core.content.FileProvider
import androidx.core.view.WindowCompat
import java.io.File
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    companion object {
        private const val CHANNEL = "com.kazenlo.app/platform"
        private const val REQ_VPN = 4101
        private const val REQ_OPEN_FILE = 4102
        private const val REQ_SAVE_FILE = 4103
        private const val MAX_FILE_BYTES = 8 * 1024 * 1024
    }

    private var pendingVpnResult: MethodChannel.Result? = null
    private var pendingVpnConfig: Map<String, Any?> = emptyMap()
    private var pendingOpenResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveText: String? = null

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        // True full-screen edge-to-edge rendering under transparent status & navigation bars
        WindowCompat.setDecorFitsSystemWindows(window, false)
        @Suppress("DEPRECATION")
        window.statusBarColor = Color.TRANSPARENT
        @Suppress("DEPRECATION")
        window.navigationBarColor = Color.TRANSPARENT
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            window.isNavigationBarContrastEnforced = false
            window.isStatusBarContrastEnforced = false
        }
    }

    override fun onDestroy() {
        // When user explicitly finishes/exits Kazenlo while VPN is OFF,
        // terminate any resident libavenroute.so so it never lingers as an orphan
        // or interferes with other proxy apps.
        if (isFinishing && !KazenloVpnService.isRunning) {
            KazenloVpnService.killOrphanCore()
        }
        super.onDestroy()
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        flutterEngine.platformViewsController.registry.registerViewFactory(
            "com.kazenlo.app/purity_webview",
            PurityWebViewFactory(flutterEngine.dartExecutor.binaryMessenger),
        )
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "registerCore" -> result.success(runCatching {
                        CoreSession.register(this, call.arguments as String)
                    }.getOrDefault(false))
                    "currentCore" -> result.success(CoreSession.snapshot())
                    "stopOwnedCore" -> result.success(runCatching {
                        CoreSession.stop(call.arguments as? Int)
                    }.getOrDefault(false))
                    "getPaths" -> {
                        result.success(
                            mapOf(
                                "filesDir" to filesDir.absolutePath,
                                "nativeLibDir" to applicationInfo.nativeLibraryDir,
                            ),
                        )
                    }
                    "startVpn" -> {
                        val cfg = mapOf<String, Any?>(
                            "mixedPort" to (call.argument<Int>("mixedPort") ?: 17890),
                            "disallowedApps" to (call.argument<List<String>>("disallowedApps") ?: emptyList<String>()),
                            "appMode" to (call.argument<String>("appMode") ?: "exclude"),
                            "mtu" to (call.argument<Int>("mtu") ?: 1400),
                            "bypassLan" to (call.argument<Boolean>("bypassLan") ?: true),
                            "ipv6" to (call.argument<Boolean>("ipv6") ?: false),
                        )
                        val prep = VpnService.prepare(this)
                        if (prep != null) {
                            pendingVpnResult = result
                            pendingVpnConfig = cfg
                            @Suppress("DEPRECATION")
                            startActivityForResult(prep, REQ_VPN)
                        } else {
                            launchVpnServiceAsync(cfg, result)
                        }
                    }
                    "stopVpn" -> {
                        KazenloVpnService.stopActiveSynchronously()
                        try {
                            val intent = Intent(this, KazenloVpnService::class.java)
                            stopService(intent)
                        } catch (_: Exception) {
                        }
                        result.success(null)
                    }
                    "isVpnRunning" -> {
                        result.success(KazenloVpnService.isRunning)
                    }
                    "setExcludeFromRecents" -> {
                        val enabled = call.argument<Boolean>("enabled") ?: false
                        try {
                            val am = getSystemService(Context.ACTIVITY_SERVICE) as ActivityManager
                            for (task in am.appTasks) {
                                task.setExcludeFromRecents(enabled)
                            }
                            result.success(true)
                        } catch (_: Exception) {
                            result.success(false)
                        }
                    }
                    "getInstalledApps" -> {
                        val includeSystem = call.argument<Boolean>("includeSystem") ?: false
                        try {
                            val pm = packageManager
                            val apps = ArrayList<Map<String, Any>>()
                            if (includeSystem) {
                                val installed = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                    pm.getInstalledApplications(PackageManager.ApplicationInfoFlags.of(0))
                                } else {
                                    @Suppress("DEPRECATION")
                                    pm.getInstalledApplications(0)
                                }
                                for (ai in installed) {
                                    val pkg = ai.packageName ?: continue
                                    if (pkg == packageName) continue
                                    val label = pm.getApplicationLabel(ai)?.toString()?.trim().orEmpty()
                                    val isSys = (ai.flags and ApplicationInfo.FLAG_SYSTEM) != 0
                                    apps.add(
                                        mapOf(
                                            "packageName" to pkg,
                                            "name" to (if (label.isNotEmpty()) label else pkg),
                                            "system" to isSys,
                                        ),
                                    )
                                }
                            } else {
                                val launchIntent = Intent(Intent.ACTION_MAIN, null).apply {
                                    addCategory(Intent.CATEGORY_LAUNCHER)
                                }
                                val resolved = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                                    pm.queryIntentActivities(
                                        launchIntent,
                                        PackageManager.ResolveInfoFlags.of(0),
                                    )
                                } else {
                                    @Suppress("DEPRECATION")
                                    pm.queryIntentActivities(launchIntent, 0)
                                }
                                val seen = HashSet<String>()
                                for (ri in resolved) {
                                    val pkg = ri.activityInfo?.packageName ?: continue
                                    if (pkg == packageName || !seen.add(pkg)) continue
                                    val label = ri.loadLabel(pm)?.toString()?.trim().orEmpty()
                                    apps.add(
                                        mapOf(
                                            "packageName" to pkg,
                                            "name" to (if (label.isNotEmpty()) label else pkg),
                                            "system" to false,
                                        ),
                                    )
                                }
                            }
                            apps.sortBy { (it["name"] as? String)?.lowercase() ?: "" }
                            result.success(apps)
                        } catch (_: Exception) {
                            result.success(emptyList<Map<String, Any>>())
                        }
                    }
                    "installApk" -> {
                        val path = call.argument<String>("path") ?: ""
                        val apkFile = File(path)
                        if (!apkFile.exists()) {
                            result.error("NOT_FOUND", "安装包文件不存在。", null)
                        } else {
                            try {
                                val uri = FileProvider.getUriForFile(
                                    this,
                                    "$packageName.fileprovider",
                                    apkFile,
                                )
                                val intent = Intent(Intent.ACTION_VIEW).apply {
                                    setDataAndType(uri, "application/vnd.android.package-archive")
                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                }
                                startActivity(intent)
                                result.success(true)
                            } catch (e: Exception) {
                                result.error("INSTALL_FAILED", e.message ?: "无法调起系统安装器", null)
                            }
                        }
                    }
                    "pickOpenFile" -> {
                        pendingOpenResult = result
                        val intent = Intent(Intent.ACTION_OPEN_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "*/*"
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_OPEN_FILE)
                    }
                    "saveFile" -> {
                        val name = call.argument<String>("name") ?: "kazenlo.yaml"
                        val text = call.argument<String>("text") ?: ""
                        pendingSaveResult = result
                        pendingSaveText = text
                        val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                            addCategory(Intent.CATEGORY_OPENABLE)
                            type = "text/plain"
                            putExtra(Intent.EXTRA_TITLE, name)
                        }
                        @Suppress("DEPRECATION")
                        startActivityForResult(intent, REQ_SAVE_FILE)
                    }
                    else -> result.notImplemented()
                }
            }
    }

    private fun launchVpnServiceAsync(cfg: Map<String, Any?>, result: MethodChannel.Result) {
        val mixedPort = (cfg["mixedPort"] as? Int) ?: 17890
        @Suppress("UNCHECKED_CAST")
        val apps = ArrayList((cfg["disallowedApps"] as? List<String>) ?: emptyList())
        val appMode = (cfg["appMode"] as? String) ?: "exclude"
        val mtu = (cfg["mtu"] as? Int) ?: 1400
        val bypassLan = (cfg["bypassLan"] as? Boolean) ?: true
        val ipv6 = (cfg["ipv6"] as? Boolean) ?: false

        val latch = KazenloVpnService.prepareStartLatch()
        val intent = Intent(this, KazenloVpnService::class.java).apply {
            action = KazenloVpnService.ACTION_START
            putExtra(KazenloVpnService.EXTRA_MIXED_PORT, mixedPort)
            putStringArrayListExtra(KazenloVpnService.EXTRA_DISALLOWED_APPS, apps)
            putExtra(KazenloVpnService.EXTRA_APP_MODE, appMode)
            putExtra(KazenloVpnService.EXTRA_MTU, mtu)
            putExtra(KazenloVpnService.EXTRA_BYPASS_LAN, bypassLan)
            putExtra(KazenloVpnService.EXTRA_IPV6, ipv6)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
        // Wait off the UI thread until VpnService actually binds the TUN fd + LocalServerSocket
        Thread({
            val sockSpec = KazenloVpnService.awaitStart(latch, 5000)
            runOnUiThread {
                if (sockSpec != null) {
                    result.success(mapOf("ok" to true, "sock" to sockSpec))
                } else {
                    result.success(
                        mapOf(
                            "ok" to false,
                            "error" to (KazenloVpnService.lastError ?: "启动 Android VPN 超时。"),
                        ),
                    )
                }
            }
        }, "kazenlo-vpn-await").start()
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQ_VPN -> {
                val res = pendingVpnResult
                val cfg = pendingVpnConfig
                pendingVpnResult = null
                pendingVpnConfig = emptyMap()
                if (res == null) return
                if (resultCode == Activity.RESULT_OK) {
                    launchVpnServiceAsync(cfg, res)
                } else {
                    res.success(mapOf("ok" to false, "error" to "未授予 Android VPN 权限。"))
                }
            }
            REQ_OPEN_FILE -> {
                val res = pendingOpenResult
                pendingOpenResult = null
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null) {
                    res?.success(null)
                    return
                }
                try {
                    val name = queryDisplayName(uri) ?: "imported.yaml"
                    val bytes = contentResolver.openInputStream(uri)?.use { it.readBytes() }
                        ?: throw IllegalStateException("无法读取所选文件")
                    if (bytes.size > MAX_FILE_BYTES) {
                        res?.error("TOO_LARGE", "配置文件大小不能超过 8 MiB。", null)
                        return
                    }
                    res?.success(
                        mapOf(
                            "name" to name,
                            "text" to String(bytes, Charsets.UTF_8),
                        ),
                    )
                } catch (e: Exception) {
                    res?.error("READ_FAILED", e.message ?: "读取文件失败", null)
                }
            }
            REQ_SAVE_FILE -> {
                val res = pendingSaveResult
                val text = pendingSaveText
                pendingSaveResult = null
                pendingSaveText = null
                val uri = if (resultCode == Activity.RESULT_OK) data?.data else null
                if (uri == null || text == null) {
                    res?.success(false)
                    return
                }
                try {
                    contentResolver.openOutputStream(uri)?.use {
                        it.write(text.toByteArray(Charsets.UTF_8))
                        it.flush()
                    }
                    res?.success(true)
                } catch (e: Exception) {
                    res?.error("WRITE_FAILED", e.message ?: "写入文件失败", null)
                }
            }
        }
    }

    private fun queryDisplayName(uri: Uri): String? {
        contentResolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null)?.use { c ->
            if (c.moveToFirst()) {
                val idx = c.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (idx >= 0) return c.getString(idx)
            }
        }
        return uri.lastPathSegment
    }
}
