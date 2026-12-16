package com.kazenlo.kazenlo

import android.content.Context
import android.os.Process
import android.system.Os
import java.io.File
import org.json.JSONObject

/** Same process as the VPN service. Activity recreation never needs a disk token. */
internal object CoreSession {
    private data class Owner(val pid: Int, val executable: String, val start: String, val json: String)
    private var owner: Owner? = null

    private fun identity(pid: Int, executable: String): String? = runCatching {
        if (pid <= 1 || pid == Process.myPid()) return null
        val proc = "/proc/$pid"
        if (Os.stat(proc).st_uid != Process.myUid() || Os.readlink("$proc/exe") != executable) return null
        val fields = File("$proc/stat").readText().substringAfterLast(") ").split(' ')
        if (fields.first() == "Z") return null
        fields[19].toLong().toString()
    }.getOrNull()

    private fun Owner.live() = identity(pid, executable) == start

    @Synchronized fun register(context: Context, json: String): Boolean {
        val pid = JSONObject(json).getInt("pid")
        val exe = File(context.applicationInfo.nativeLibraryDir, "libavenroute.so").canonicalPath
        val start = identity(pid, exe) ?: return false
        val current = owner
        if (current != null && current.live() && (current.pid != pid || current.start != start)) return false
        owner = Owner(pid, exe, start, json)
        return true
    }

    @Synchronized fun owns(pid: Int): Boolean = owner?.let { it.pid == pid && it.live() } == true

    @Synchronized fun snapshot(): String? = owner?.takeIf { it.live() }?.json

    @Synchronized fun stop(expectedPid: Int? = null): Boolean {
        val target = owner ?: return true
        if (expectedPid != null && target.pid != expectedPid) return false
        for (signal in intArrayOf(15, 9)) {
            if (!target.live()) break
            Process.sendSignal(target.pid, signal)
            for (i in 0 until 10) {
                if (!target.live()) break
                Thread.sleep(15)
            }
        }
        if (target.live()) return false
        owner = null
        return true
    }
}
