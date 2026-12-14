package com.kazenlo.kazenlo

import android.app.Activity
import android.app.ActivityManager
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.net.VpnService
import android.os.Build
import android.provider.OpenableColumns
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
    private var pendingVpnPort: Int = 7890
    private var pendingDisallowedApps: ArrayList<String> = arrayListOf()
    private var pendingOpenResult: MethodChannel.Result? = null
    private var pendingSaveResult: MethodChannel.Result? = null
    private var pendingSaveText: String? = null

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, CHANNEL)
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    "getPaths" -> {
                        result.success(
                            mapOf(
                                "filesDir" to filesDir.absolutePath,
                                "nativeLibDir" to applicationInfo.nativeLibraryDir,
                            ),
                        )
                    }
                    "startVpn" -> {
                        val port = call.argument<Int>("mixedPort") ?: 7890
                        val rawList = call.argument<List<String>>("disallowedApps") ?: emptyList()
                        val disallowed = ArrayList(rawList)
                        val prep = VpnService.prepare(this)
                        if (prep != null) {
                            pendingVpnResult = result
                            pendingVpnPort = port
                            pendingDisallowedApps = disallowed
                            @Suppress("DEPRECATION")
                            startActivityForResult(prep, REQ_VPN)
                        } else {
                            launchVpnService(port, disallowed)
                            result.success(true)
                        }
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
                        try {
                            val pm = packageManager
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
                            val apps = ArrayList<Map<String, String>>()
                            for (ri in resolved) {
                                val pkg = ri.activityInfo?.packageName ?: continue
                                if (pkg == packageName || !seen.add(pkg)) continue
                                val label = ri.loadLabel(pm)?.toString()?.trim().orEmpty()
                                apps.add(
                                    mapOf(
                                        "packageName" to pkg,
                                        "name" to (if (label.isNotEmpty()) label else pkg),
                                    ),
                                )
                            }
                            apps.sortBy { it["name"]?.lowercase() ?: "" }
                            result.success(apps)
                        } catch (e: Exception) {
                            result.success(emptyList<Map<String, String>>())
                        }
                    }
                    "stopVpn" -> {
                        val intent = Intent(this, KazenloVpnService::class.java).apply {
                            action = KazenloVpnService.ACTION_STOP
                        }
                        startService(intent)
                        result.success(null)
                    }
                    "isVpnRunning" -> {
                        result.success(KazenloVpnService.isRunning)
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

    private fun launchVpnService(mixedPort: Int, disallowedApps: ArrayList<String>) {
        val intent = Intent(this, KazenloVpnService::class.java).apply {
            action = KazenloVpnService.ACTION_START
            putExtra(KazenloVpnService.EXTRA_MIXED_PORT, mixedPort)
            putStringArrayListExtra(KazenloVpnService.EXTRA_DISALLOWED_APPS, disallowedApps)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            startForegroundService(intent)
        } else {
            startService(intent)
        }
    }

    @Deprecated("Deprecated in Java")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        super.onActivityResult(requestCode, resultCode, data)
        when (requestCode) {
            REQ_VPN -> {
                val res = pendingVpnResult
                pendingVpnResult = null
                if (resultCode == Activity.RESULT_OK) {
                    launchVpnService(pendingVpnPort, pendingDisallowedApps)
                    res?.success(true)
                } else {
                    res?.success(false)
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
        return null
    }
}
