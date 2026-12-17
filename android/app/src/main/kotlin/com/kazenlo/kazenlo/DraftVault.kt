package com.kazenlo.kazenlo

import android.content.Context
import android.security.keystore.KeyGenParameterSpec
import android.security.keystore.KeyProperties
import android.util.AtomicFile
import android.util.Base64
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.KeyStore
import java.security.MessageDigest
import java.util.concurrent.Executors
import javax.crypto.Cipher
import javax.crypto.KeyGenerator
import javax.crypto.SecretKey
import javax.crypto.spec.GCMParameterSpec

/** UI process only. Serialized off the main thread, never sent over Binder. */
internal object DraftVault {
    private const val alias = "kazenlo.drafts.v1"
    private val io = Executors.newSingleThreadExecutor()
    private val key: SecretKey by lazy {
        val store = KeyStore.getInstance("AndroidKeyStore").apply { load(null) }
        store.getKey(alias, null) as? SecretKey ?: KeyGenerator.getInstance(
            KeyProperties.KEY_ALGORITHM_AES, "AndroidKeyStore"
        ).apply {
            init(KeyGenParameterSpec.Builder(alias,
                KeyProperties.PURPOSE_ENCRYPT or KeyProperties.PURPOSE_DECRYPT)
                .setBlockModes(KeyProperties.BLOCK_MODE_GCM)
                .setEncryptionPaddings(KeyProperties.ENCRYPTION_PADDING_NONE).build())
        }.generateKey()
    }

    fun register(context: Context, channel: MethodChannel) {
        val app = context.applicationContext
        channel.setMethodCallHandler { call, result ->
            io.execute {
                try {
                    val dir = File(app.noBackupFilesDir, "drafts").apply { mkdirs() }
                    val digest = MessageDigest.getInstance("SHA-256")
                    val id = digest.digest(call.argument<String>("id")!!.toByteArray())
                    val file = AtomicFile(File(dir, Base64.encodeToString(id, Base64.NO_WRAP or Base64.NO_PADDING or Base64.URL_SAFE)))
                    when (call.method) {
                        "read" -> {
                            val cutoff = System.currentTimeMillis() - 7L * 86400000
                            dir.listFiles()?.filter { it.lastModified() < cutoff }?.forEach { it.delete() }
                            if (!file.baseFile.exists()) result.success(null)
                            else {
                                val data = file.readFully()
                                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                                cipher.init(Cipher.DECRYPT_MODE, key, GCMParameterSpec(128, data, 0, 12))
                                cipher.updateAAD(id)
                                result.success(String(cipher.doFinal(data, 12, data.size - 12), Charsets.UTF_8))
                            }
                        }
                        "write" -> {
                            val body = call.argument<String>("body")
                            if (body == null) file.delete()
                            else {
                                val cipher = Cipher.getInstance("AES/GCM/NoPadding")
                                cipher.init(Cipher.ENCRYPT_MODE, key)
                                cipher.updateAAD(id)
                                val bytes = cipher.doFinal(body.toByteArray())
                                val out = file.startWrite()
                                try {
                                    out.write(cipher.iv)
                                    out.write(bytes)
                                    file.finishWrite(out)
                                } catch (e: Exception) {
                                    file.failWrite(out)
                                    throw e
                                }
                            }
                            result.success(null)
                        }
                        else -> result.notImplemented()
                    }
                } catch (_: Exception) {
                    result.error("draft", "Draft unavailable", null)
                }
            }
        }
    }
}
