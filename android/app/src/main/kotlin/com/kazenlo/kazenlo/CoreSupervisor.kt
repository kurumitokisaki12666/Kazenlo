package com.kazenlo.kazenlo

import android.content.Context
import android.os.Handler
import android.os.HandlerThread
import android.os.Process
import java.io.File
import java.net.HttpURLConnection
import java.net.Proxy
import java.net.URL
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit
import org.json.JSONObject

/** Lives only in :vpn. Commands, session replacement and TUN transitions are serialized. */
internal object CoreSupervisor {
    val worker = Handler(HandlerThread("kazenlo-control").apply { start() }.looper)
    private var child: java.lang.Process? = null
    private val logs = ArrayDeque<String>()

    @Synchronized private fun log(line: String) {
        if (logs.size >= 96) logs.removeFirst()
        logs.addLast(line.take(512))
    }

    @Synchronized fun drain(): ArrayList<String> =
        ArrayList(logs).also { logs.clear() }

    fun start(context: Context, path: String, version: String, secret: String): String {
        check(CoreSession.snapshot() == null && child == null)
        val file = File(path).canonicalFile
        require(file.parentFile == context.filesDir.canonicalFile &&
            file.name.matches(Regex("""running-[0-9]+\.(yaml|toml)""")) && file.isFile)
        val exe = File(context.applicationInfo.nativeLibraryDir, "libavenroute.so").canonicalPath
        // API 24 has no public Process.pid(). exec preserves the shell PID.
        // The script is constant. Both paths are positional arguments, never interpolated.
        val p = ProcessBuilder("/system/bin/sh", "-c", "echo \$\$; exec \"\$1\" \"\$2\"", "core", exe, file.path)
            .directory(context.filesDir).apply {
                environment()["KAZENLO_OWNER_PID"] = Process.myPid().toString()
            }.start()
        child = p
        val ready = CountDownLatch(1)
        val valid = java.util.concurrent.atomic.AtomicBoolean()
        val session = JSONObject().put("version", version).put("secret", secret)
        val needsApi = file.extension == "yaml"
        Thread({
            runCatching { p.errorStream.bufferedReader().useLines { lines ->
                lines.forEach { log("E$it") }
            } }
        }, "core-errors").start()
        Thread({
            try {
                p.inputStream.bufferedReader().use { input ->
                    session.put("pid", input.readLine().toInt())
                    var banner = false
                    input.forEachLine { line ->
                        log("O$line")
                        if (ready.count == 0L) return@forEachLine
                        when {
                            line == "AvenRoute $version" -> banner = true
                            line.startsWith("MIXED ") -> session.put("mixed", line.substring(6))
                            line.startsWith("SOCKS5 ") -> session.put("socks", line.substring(7))
                            line.startsWith("HTTP CONNECT ") -> session.put("http", line.substring(13))
                            line.startsWith("API ") -> session.put("apiUrl", line.substring(4))
                        }
                        if (banner && (session.has("mixed") || session.has("socks") || session.has("http"))
                            && (!needsApi || session.has("apiUrl"))) {
                            valid.set(true)
                            ready.countDown()
                        }
                    }
                }
            } catch (_: Exception) {
                p.destroy()
            } finally {
                ready.countDown()
                p.waitFor()
                worker.post {
                    if (child === p) {
                        child = null
                        KazenloVpnService.coreExited()
                    }
                }
            }
        }, "core-output").start()
        try {
            check(ready.await(35, TimeUnit.SECONDS) && valid.get())
            if (needsApi) {
                require(secret.isNotBlank())
                val url = session.getString("apiUrl")
                require(url.matches(Regex("""http://127\.0\.0\.1:[0-9]+""")))
            }
            val json = session.toString()
            check(CoreSession.register(context, json))
            if (needsApi) {
                val info = request("/version")
                check(info.getString("core") == "AvenRoute" && info.getString("version") == version)
            }
            return json
        } catch (e: Exception) {
            p.destroy()
            // Reaper clears child on exit. Never admit a second core until then.
            throw e
        } finally {
            file.delete()
        }
    }

    fun stop(pid: Int? = null): Boolean {
        if (!CoreSession.stop(pid)) return false
        child = null
        return true
    }

    fun request(path: String, body: JSONObject? = null): JSONObject {
        val owner = checkNotNull(CoreSession.snapshot())
        val session = JSONObject(owner)
        val base = session.getString("apiUrl")
        require(base.matches(Regex("""http://127\.0\.0\.1:[0-9]+""")))
        val conn = URL(base + path).openConnection(Proxy.NO_PROXY) as HttpURLConnection
        try {
            conn.instanceFollowRedirects = false
            conn.connectTimeout = 1200
            conn.readTimeout = 5000
            conn.setRequestProperty("Authorization", "Bearer " + session.getString("secret"))
            if (body != null) {
                conn.requestMethod = "POST"
                conn.setRequestProperty("Content-Type", "application/json")
                conn.doOutput = true
                val bytes = body.toString().toByteArray()
                conn.setFixedLengthStreamingMode(bytes.size)
                conn.outputStream.use { it.write(bytes) }
            }
            val code = conn.responseCode
            check(code in 200..299 && owner == CoreSession.snapshot())
            if (code == 204) return JSONObject()
            return conn.inputStream.bufferedReader().use { JSONObject(it.readText()) }
        } finally {
            conn.disconnect()
        }
    }
}
