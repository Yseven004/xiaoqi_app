package com.example.xiaoqi_app

import android.app.Activity
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Parcelable
import android.provider.OpenableColumns
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.EventChannel
import java.io.File
import java.util.UUID
import java.util.concurrent.Executors

internal class AndroidShareReceiver(private val activity: Activity) {
    private val cache = File(activity.cacheDir, "incoming-share")
    private val io = Executors.newSingleThreadExecutor()
    private val pending = mutableListOf<Map<String, Any>>()
    private var sink: EventChannel.EventSink? = null
    private var channel: EventChannel? = null

    fun bind(messenger: BinaryMessenger) {
        channel = EventChannel(messenger, "xiaoqi_app/android_shares").also {
            it.setStreamHandler(object : EventChannel.StreamHandler {
                override fun onListen(arguments: Any?, events: EventChannel.EventSink) {
                    sink = events
                    pending.forEach(events::success)
                    pending.clear()
                }

                override fun onCancel(arguments: Any?) {
                    sink = null
                }
            })
        }
    }

    fun unbind() {
        channel?.setStreamHandler(null)
        channel = null
        sink = null
    }

    fun close() {
        io.shutdown()
    }

    fun take(intent: Intent, coldStart: Boolean): Intent {
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE &&
            (action != Intent.ACTION_VIEW || intent.type == null)
        ) return intent

        // Leave URI grants with this Activity while consuming the content on
        // the worker. Prevent Flutter's share plugin from reading it a second time.
        io.execute {
            val sources = runCatching { sources(intent) }.getOrDefault(emptyList())
            val expiresBefore = System.currentTimeMillis() - 24L * 60 * 60 * 1000
            cache.listFiles()?.filter { it.lastModified() < expiresBefore }
                ?.forEach { it.deleteRecursively() }
            val files = sources.mapNotNull { (uri, mime) -> stage(uri, mime) }
            val payload = mapOf("files" to files, "coldStart" to coldStart)
            activity.runOnUiThread {
                if (!activity.isDestroyed) {
                    val listener = sink
                    if (listener == null) pending.add(payload) else listener.success(payload)
                }
            }
        }
        return Intent()
    }

    @Suppress("DEPRECATION")
    private fun sources(intent: Intent): List<Pair<Uri, String?>> = when (intent.action) {
        Intent.ACTION_SEND -> {
            val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableExtra<Parcelable>(Intent.EXTRA_STREAM) as? Uri
            }
            if (uri == null) emptyList() else listOf(uri to intent.type)
        }
        Intent.ACTION_SEND_MULTIPLE -> {
            val values = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
                intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
            } else {
                intent.getParcelableArrayListExtra<Parcelable>(Intent.EXTRA_STREAM)
            }.orEmpty()
            val types = intent.getStringArrayExtra(Intent.EXTRA_MIME_TYPES)
            values.mapIndexedNotNull { index, value ->
                (value as? Uri)?.let { it to types?.getOrNull(index) }
            }
        }
        else -> intent.data?.let { listOf(it to intent.type) }.orEmpty()
    }

    private fun stage(uri: Uri, providedMime: String?): Map<String, String>? {
        val authority = uri.authority ?: return null
        @Suppress("DEPRECATION")
        if (uri.scheme != "content" ||
            activity.packageManager.resolveContentProvider(authority, 0)?.packageName == activity.packageName
        ) return null
        val resolver = activity.contentResolver
        var stagedDirectory: File? = null
        return try {
            val reportedMime = providedMime?.takeUnless { it == "application/octet-stream" }
            val mime = reportedMime ?:
                runCatching { resolver.getType(uri) }.getOrNull() ?: "application/octet-stream"
            val extension = MimeTypeMap.getSingleton().getExtensionFromMimeType(mime)
            val fallbackName = if (extension == null) "共享文件" else "共享文件." + extension
            val rawName = resolver.query(
                uri, arrayOf(OpenableColumns.DISPLAY_NAME), null, null, null
            )?.use { cursor ->
                if (cursor.moveToFirst()) cursor.getString(0) else null
            }
            val name = rawName?.substringAfterLast('/')?.substringAfterLast('\\')
                ?.filterNot(Char::isISOControl)
                ?.takeIf { it.isNotBlank() && it != "." && it != ".." } ?: fallbackName
            val dir = File(cache, UUID.randomUUID().toString())
            if (!dir.mkdirs()) return null
            stagedDirectory = dir
            val file = File(dir, name)
            resolver.openInputStream(uri)?.use { input ->
                file.outputStream().use { output -> input.copyTo(output) }
            } ?: throw IllegalStateException("Shared file is unavailable")
            mapOf(
                "path" to file.path,
                "type" to if (mime.startsWith("image/")) "image" else "file",
                "mimeType" to mime,
            )
        } catch (_: Exception) {
            stagedDirectory?.deleteRecursively()
            null
        }
    }
}
