package com.kazenlo.kazenlo

import android.annotation.SuppressLint
import android.content.Context
import android.graphics.Color
import android.net.http.SslError
import android.view.View
import android.webkit.SslErrorHandler
import android.webkit.WebChromeClient
import android.webkit.WebResourceRequest
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.webkit.ProxyConfig
import androidx.webkit.ProxyController
import androidx.webkit.WebViewFeature
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMessageCodec
import io.flutter.plugin.platform.PlatformView
import io.flutter.plugin.platform.PlatformViewFactory
import java.util.concurrent.Executor

class PurityWebViewFactory(
    private val messenger: BinaryMessenger,
) : PlatformViewFactory(StandardMessageCodec.INSTANCE) {
    override fun create(context: Context, viewId: Int, args: Any?): PlatformView {
        @Suppress("UNCHECKED_CAST")
        val params = args as? Map<String, Any?> ?: emptyMap()
        return PurityWebView(context, messenger, viewId, params)
    }
}

@SuppressLint("SetJavaScriptEnabled")
class PurityWebView(
    context: Context,
    messenger: BinaryMessenger,
    viewId: Int,
    params: Map<String, Any?>,
) : PlatformView {
    private val webView: WebView = WebView(context)
    private val channel = MethodChannel(messenger, "com.kazenlo.app/purity_webview_$viewId")
    private val mainExecutor = Executor { command -> webView.post(command) }

    init {
        val initialUrl = (params["url"] as? String) ?: "https://ippure.com/"
        val proxyPort = (params["proxyPort"] as? Int) ?: 0
        val dark = (params["dark"] as? Boolean) ?: true

        webView.setBackgroundColor(if (dark) Color.parseColor("#141924") else Color.WHITE)
        webView.settings.apply {
            javaScriptEnabled = true
            domStorageEnabled = true
            loadWithOverviewMode = true
            useWideViewPort = true
            builtInZoomControls = true
            displayZoomControls = false
            mixedContentMode = WebSettings.MIXED_CONTENT_COMPATIBILITY_MODE
            cacheMode = WebSettings.LOAD_NO_CACHE
            userAgentString =
                "Mozilla/5.0 (Linux; Android 14; Mobile) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/128.0.0.0 Mobile Safari/537.36"
        }

        webView.webChromeClient = object : WebChromeClient() {
            override fun onProgressChanged(view: WebView?, newProgress: Int) {
                channel.invokeMethod("progress", newProgress)
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(
                view: WebView?,
                request: WebResourceRequest?,
            ): Boolean {
                val u = request?.url?.toString() ?: return false
                return !(u.startsWith("http://") || u.startsWith("https://"))
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                channel.invokeMethod("pageFinished", url ?: "")
            }

            @SuppressLint("WebViewClientOnReceivedSslError")
            override fun onReceivedSslError(
                view: WebView?,
                handler: SslErrorHandler?,
                error: SslError?,
            ) {
                handler?.proceed()
            }
        }

        channel.setMethodCallHandler { call, result ->
            when (call.method) {
                "loadUrl" -> {
                    val url = call.argument<String>("url") ?: ""
                    val port = call.argument<Int>("proxyPort") ?: 0
                    applyProxyAndLoad(port, url)
                    result.success(null)
                }
                "reload" -> {
                    val port = call.argument<Int>("proxyPort") ?: 0
                    applyProxyAndReload(port)
                    result.success(null)
                }
                "goBack" -> {
                    if (webView.canGoBack()) {
                        webView.goBack()
                        result.success(true)
                    } else {
                        result.success(false)
                    }
                }
                else -> result.notImplemented()
            }
        }

        applyProxyAndLoad(proxyPort, initialUrl)
    }

    private fun applyProxy(proxyPort: Int, onDone: () -> Unit) {
        if (!WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
            onDone()
            return
        }
        try {
            val ctrl = ProxyController.getInstance()
            if (proxyPort > 0) {
                val cfg = ProxyConfig.Builder()
                    .addProxyRule("http://127.0.0.1:$proxyPort")
                    .addBypassRule("localhost")
                    .addBypassRule("127.0.0.1")
                    .build()
                ctrl.setProxyOverride(cfg, mainExecutor, onDone)
            } else {
                ctrl.clearProxyOverride(mainExecutor, onDone)
            }
        } catch (_: Exception) {
            onDone()
        }
    }

    private fun applyProxyAndLoad(proxyPort: Int, url: String) {
        applyProxy(proxyPort) {
            if (url.isNotEmpty()) {
                webView.loadUrl(url)
            }
        }
    }

    private fun applyProxyAndReload(proxyPort: Int) {
        applyProxy(proxyPort) {
            webView.reload()
        }
    }

    override fun getView(): View = webView

    override fun dispose() {
        channel.setMethodCallHandler(null)
        try {
            if (WebViewFeature.isFeatureSupported(WebViewFeature.PROXY_OVERRIDE)) {
                ProxyController.getInstance().clearProxyOverride(mainExecutor) {}
            }
        } catch (_: Exception) {
        }
        webView.stopLoading()
        webView.destroy()
    }
}
