package com.kazenlo.kazenlo

import android.app.Service
import android.content.Intent
import android.os.*

/** Private Binder control plane. Never replace VpnService.onBind, used by Android. */
class VpnControlService : Service() {
    private val endpoint by lazy {
        Messenger(Handler(CoreSupervisor.worker.looper) { msg ->
            if (msg.sendingUid != Process.myUid()) return@Handler true
            val args = msg.data
            val result = Bundle()
            try {
                when (args.getString("op")) {
                    "launchCore" -> result.putString("value", CoreSupervisor.start(
                        this, args.getString("path")!!, args.getString("version")!!,
                        args.getString("secret").orEmpty()
                    ))
                    "currentCore" -> result.putString("value", CoreSession.snapshot())
                    "stopOwnedCore" -> {
                        val pid = args.getInt("pid")
                        check(pid > 1)
                        if (CoreSession.owns(pid)) KazenloVpnService.disconnect()
                        result.putBoolean("value", CoreSupervisor.stop(pid))
                    }
                    "stopVpn" -> KazenloVpnService.disconnect()
                    "isVpnRunning" -> result.putBoolean("value", KazenloVpnService.connected())
                    "coreLogs" -> result.putStringArrayList("value", CoreSupervisor.drain())
                    "servicePid" -> result.putInt("value", Process.myPid())
                    else -> error("Unsupported command")
                }
            } catch (_: Exception) {
                result.putString("error", "服务操作失败，请检查内核状态、配置与端口。")
            }
            runCatching { msg.replyTo.send(Message.obtain().apply { arg1 = msg.arg1; data = result }) }
            true
        })
    }

    override fun onBind(intent: Intent) = endpoint.binder
    override fun onUnbind(intent: Intent): Boolean {
        CoreSupervisor.worker.post {
            if (!KazenloVpnService.started()) CoreSupervisor.stop()
        }
        return false
    }
}
