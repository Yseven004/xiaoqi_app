package com.example.xiaoqi_app

import android.Manifest
import android.annotation.TargetApi
import android.content.Context
import android.content.Intent
import android.content.pm.PackageManager
import android.net.ConnectivityManager
import android.net.NetworkCapabilities
import android.os.Build
import android.os.Bundle
import android.view.KeyEvent
import android.view.View
import android.view.ViewGroup.LayoutParams.MATCH_PARENT
import android.widget.FrameLayout
import android.window.OnBackInvokedCallback
import android.window.OnBackInvokedDispatcher
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel

class MainActivity : FlutterActivity() {
    private var annotationEditorBack: (() -> Unit)? = null
    private var unregisterAnnotationEditorBack: (() -> Unit)? = null
    private var pendingNotificationPermission: MethodChannel.Result? = null

    private val sharing by lazy { AndroidShareReceiver(this) }
    private val appUpdate by lazy { AndroidAppUpdate(this) }
    private val backupDocument by lazy { AccountBackupDocument(this) }

    override fun onCreate(savedInstanceState: Bundle?) {
        setIntent(sharing.take(intent, coldStart = true))
        super.onCreate(savedInstanceState)
        UpdateDownloadService.clearReadyNotificationIfInstalled(applicationContext)
    }

    override fun onResume() {
        super.onResume()
        AppVisibility.foreground = true
    }

    override fun onPause() {
        AppVisibility.foreground = false
        super.onPause()
    }

    override fun onNewIntent(intent: Intent) {
        super.onNewIntent(sharing.take(intent, coldStart = false))
    }

    override fun onDestroy() {
        backupDocument.close()
        appUpdate.close()
        sharing.close()
        super.onDestroy()
    }

    private fun networkState(): Map<String, Boolean> {
        val connectivity = getSystemService(Context.CONNECTIVITY_SERVICE) as ConnectivityManager
        val network = connectivity.activeNetwork
        val capabilities = if (network != null) {
            connectivity.getNetworkCapabilities(network)
        } else {
            null
        }
        return mapOf(
            "connected" to
                (capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_INTERNET) == true),
            "unmetered" to
                (capabilities?.hasCapability(NetworkCapabilities.NET_CAPABILITY_NOT_METERED) == true),
        )
    }

    private fun requestNotificationPermission(result: MethodChannel.Result) {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.TIRAMISU ||
            checkSelfPermission(Manifest.permission.POST_NOTIFICATIONS) ==
            PackageManager.PERMISSION_GRANTED
        ) {
            result.success(true)
            return
        }
        if (pendingNotificationPermission != null) {
            result.error("notification_request_busy", "正在请求通知权限。", null)
            return
        }
        pendingNotificationPermission = result
        try {
            requestPermissions(
                arrayOf(Manifest.permission.POST_NOTIFICATIONS),
                REQUEST_NOTIFICATIONS,
            )
        } catch (_: Exception) {
            pendingNotificationPermission = null
            result.error("notification_request_failed", "无法请求通知权限。", null)
        }
    }

    override fun onRequestPermissionsResult(
        requestCode: Int,
        permissions: Array<out String>,
        grantResults: IntArray,
    ) {
        super.onRequestPermissionsResult(requestCode, permissions, grantResults)
        if (requestCode != REQUEST_NOTIFICATIONS) return
        val pending = pendingNotificationPermission
        pendingNotificationPermission = null
        pending?.success(
            grantResults.isNotEmpty() && grantResults[0] == PackageManager.PERMISSION_GRANTED,
        )
    }

    private companion object {
        const val REQUEST_NOTIFICATIONS = 0x5048
    }

    @Deprecated("Used for the system package installer and unknown-source settings")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (!appUpdate.onResult(requestCode, resultCode) &&
            !backupDocument.onResult(requestCode, resultCode, data)) {
            super.onActivityResult(requestCode, resultCode, data)
        }
    }

    override fun setContentView(view: View) {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            super.setContentView(view)
            return
        }
        // Older Android versions dispatch BACK to the focused hierarchy before the IME.
        val content = object : FrameLayout(this) {
            private var trackingBack = false

            override fun dispatchKeyEventPreIme(event: KeyEvent): Boolean {
                if (event.keyCode == KeyEvent.KEYCODE_BACK) {
                    if (event.action == KeyEvent.ACTION_DOWN && annotationEditorBack != null) {
                        trackingBack = true
                        return true
                    }
                    if (event.action == KeyEvent.ACTION_UP && trackingBack) {
                        trackingBack = false
                        if (!event.isCanceled) annotationEditorBack?.invoke()
                        return true
                    }
                }
                return super.dispatchKeyEventPreIme(event)
            }
        }
        content.addView(view, FrameLayout.LayoutParams(MATCH_PARENT, MATCH_PARENT))
        super.setContentView(content)
    }

    private fun setAnnotationEditorBack(callback: (() -> Unit)?) {
        if ((annotationEditorBack == null) == (callback == null)) return
        annotationEditorBack = callback
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            unregisterAnnotationEditorBack?.invoke()
            unregisterAnnotationEditorBack = callback?.let(::registerAnnotationEditorBack)
        }
    }

    @TargetApi(Build.VERSION_CODES.TIRAMISU)
    private fun registerAnnotationEditorBack(callback: () -> Unit): () -> Unit {
        val dispatcher = onBackInvokedDispatcher
        val invoked = OnBackInvokedCallback {
            if (annotationEditorBack === callback) callback()
        }
        dispatcher.registerOnBackInvokedCallback(OnBackInvokedDispatcher.PRIORITY_OVERLAY, invoked)
        return { dispatcher.unregisterOnBackInvokedCallback(invoked) }
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        setAnnotationEditorBack(null)
        sharing.unbind()
        super.cleanUpFlutterEngine(flutterEngine)
    }

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        sharing.bind(flutterEngine.dartExecutor.binaryMessenger)
        ChatImageClipboard.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        NoteVideoFrames.register(applicationContext, flutterEngine.dartExecutor.binaryMessenger)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pi/account_backup")
            .setMethodCallHandler(backupDocument::handle)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "pi/android_update")
            .setMethodCallHandler(appUpdate::handle)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "pi/android_update_download",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "network" -> result.success(networkState())
                "notifications" -> requestNotificationPermission(result)
                "status" -> result.success(
                    mapOf(
                        "state" to UpdateDownloadState.state,
                        "versionCode" to UpdateDownloadState.versionCode,
                        "versionName" to UpdateDownloadState.versionName,
                        "percent" to UpdateDownloadState.percent,
                        "message" to UpdateDownloadState.message,
                    ),
                )
                "start" -> {
                    val url = call.argument<String>("url")
                    val size = call.argument<Number>("size")?.toLong() ?: 0L
                    val sha256 = call.argument<String>("sha256").orEmpty()
                    val versionCode = call.argument<Number>("versionCode")?.toLong() ?: 0L
                    val versionName = call.argument<String>("versionName").orEmpty()
                    if (url == null ||
                        !url.startsWith("https://") ||
                        size <= 0 ||
                        !Regex("^[a-fA-F0-9]{64}$").matches(sha256) ||
                        versionCode <= 0
                    ) {
                        result.error("invalid_request", "更新参数不正确。", null)
                    } else {
                        UpdateDownloadService.start(
                            applicationContext,
                            UpdateDownloadRequest(url, size, sha256, versionCode, versionName),
                        )
                        result.success(true)
                    }
                }
                else -> result.notImplemented()
            }
        }
        flutterEngine.plugins.add(FastOcrChannel())
        flutterEngine.plugins.add(OfflineSpeechChannel())

        val bookDownloads = BookDownloads(applicationContext)
        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "xiaoqi_app/book_downloads",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "saveVerifiedBook" -> bookDownloads.save(call, result)
                "saveTaskArtifact" -> bookDownloads.saveTaskArtifact(call, result)
                "isTaskArtifactSaved" -> bookDownloads.isTaskArtifactSaved(call, result)
                else -> result.notImplemented()
            }
        }

        MethodChannel(
            flutterEngine.dartExecutor.binaryMessenger,
            "xiaoqi_app/runtime_config",
        ).setMethodCallHandler { call, result ->
            when (call.method) {
                "shareToWechat" -> {
                    val url = call.argument<String>("url")
                    val uri = url?.let { android.net.Uri.parse(it) }
                    if (uri?.scheme !in setOf("https", "http") || uri?.host.isNullOrEmpty()) {
                        result.success(false)
                    } else {
                        val send = Intent(Intent.ACTION_SEND).apply {
                            type = "text/plain"
                            setPackage("com.tencent.mm")
                            putExtra(Intent.EXTRA_TEXT, url)
                        }
                        try {
                            startActivity(send)
                            result.success(true)
                        } catch (_: android.content.ActivityNotFoundException) {
                            result.success(false)
                        } catch (_: SecurityException) {
                            result.success(false)
                        }
                    }
                }
                "openWechat" -> {
                    val intent = packageManager.getLaunchIntentForPackage("com.tencent.mm")
                    if (intent == null) {
                        result.success(false)
                    } else {
                        try {
                            startActivity(intent)
                            result.success(true)
                        } catch (_: android.content.ActivityNotFoundException) {
                            result.success(false)
                        }
                    }
                }
                "setAnnotationEditorBackEnabled" -> {
                    val enabled = call.argument<Boolean>("enabled") == true
                    setAnnotationEditorBack(
                        if (enabled) flutterEngine.navigationChannel::popRoute else null,
                    )
                    result.success(null)
                }
                "setCompanionBrightness" -> {
                    val brightness = call.argument<Double>("brightness")
                    val attributes = window.attributes
                    attributes.screenBrightness = brightness?.coerceIn(0.05, 1.0)?.toFloat() ?: -1f
                    window.attributes = attributes
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
