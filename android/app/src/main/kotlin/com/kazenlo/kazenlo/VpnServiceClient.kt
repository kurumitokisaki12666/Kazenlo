package com.kazenlo.kazenlo

import android.content.*
import android.os.*
import io.flutter.plugin.common.MethodChannel

/** Activity-scoped connection. A dead binder never implies a dead VPN. */
internal class VpnServiceClient(private val context: Context) : ServiceConnection {
    private var remote: Messenger? = null
    private var bound = false
    private var next = 0
    private val pending = mutableMapOf<Int, MethodChannel.Result>()
    private val timeouts = mutableMapOf<Int, Runnable>()
    private val waiting = mutableMapOf<Int, Bundle>()
    private val main = Handler(Looper.getMainLooper())
    private val replies = Messenger(Handler(Looper.getMainLooper()) { msg ->
        timeouts.remove(msg.arg1)?.let { main.removeCallbacks(it) }
        val result = pending.remove(msg.arg1) ?: return@Handler true
        val error = msg.data.getString("error")
        @Suppress("DEPRECATION")
        if (error == null) result.success(msg.data.get("value"))
        else result.error("CONTROL", error, null)
        true
    })

    fun call(op: String, args: Bundle, result: MethodChannel.Result) {
        val id = ++next
        pending[id] = result
        args.putString("op", op)
        val expiry = Runnable {
            timeouts.remove(id)
            waiting.remove(id)
            pending.remove(id)?.error("TIMEOUT", "正在恢复服务连接", null)
        }
        timeouts[id] = expiry
        main.postDelayed(expiry, if (op == "launchCore" || op == "currentCore") 44000L else 12000L)
        if (remote != null) {
            send(id, args)
        } else {
            waiting[id] = args
            if (!bound) {
                bound = runCatching {
                    context.bindService(Intent(context, VpnControlService::class.java), this, Context.BIND_AUTO_CREATE)
                }.getOrDefault(false)
                if (!bound) close()
            }
        }
    }

    private fun send(id: Int, args: Bundle) {
        try {
            remote!!.send(Message.obtain().apply { arg1 = id; data = args; replyTo = replies })
        } catch (_: RemoteException) {
            close()
        }
    }

    override fun onServiceConnected(name: ComponentName, binder: IBinder) {
        if (!bound) return
        remote = Messenger(binder)
        val queued = waiting.toMap()
        waiting.clear()
        for ((id, args) in queued) if (remote != null) send(id, args)
    }

    override fun onServiceDisconnected(name: ComponentName) = close()
    override fun onBindingDied(name: ComponentName) = close()
    override fun onNullBinding(name: ComponentName) = close()

    fun close() {
        if (bound) runCatching { context.unbindService(this) }
        bound = false
        remote = null
        main.removeCallbacksAndMessages(null)
        waiting.clear()
        timeouts.clear()
        val requests = pending.values.toList()
        pending.clear()
        requests.forEach { it.error("DISCONNECTED", "服务连接已断开", null) }
    }
}
