package com.example.xiaoqi_app

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.graphics.BitmapFactory
import android.os.Handler
import android.os.Looper
import androidx.core.content.FileProvider
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** The clipboard grants access to one generated URI, never to a supplied path. */
object ChatImageClipboard {
    private val io = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    fun register(context: Context, messenger: BinaryMessenger) {
        MethodChannel(messenger, "pi/chat_image_clipboard").setMethodCallHandler { call, result ->
            if (call.method != "copyImage") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.arguments as? ByteArray
            if (bytes == null || bytes.isEmpty()) {
                result.success(false)
                return@setMethodCallHandler
            }
            io.execute {
                val clip = runCatching { prepare(context, bytes) }.getOrNull()
                main.post {
                    val copied = clip != null && runCatching {
                        val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as ClipboardManager
                        clipboard.setPrimaryClip(clip)
                    }.isSuccess
                    result.success(copied)
                }
            }
        }
    }

    private fun prepare(context: Context, bytes: ByteArray): ClipData? {
        val image = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, image)
        if (image.outWidth <= 0 || image.outHeight <= 0) return null
        val suffix = when (image.outMimeType) {
            "image/png" -> ".png"
            "image/jpeg" -> ".jpg"
            "image/webp" -> ".webp"
            "image/gif" -> ".gif"
            "image/heif", "image/heic" -> ".heic"
            "image/avif" -> ".avif"
            else -> return null
        }
        val directory = File(context.cacheDir, "chat_image_clipboard")
        if (!directory.isDirectory && !directory.mkdirs()) return null
        // Retain recent URIs while receiving apps finish reading them.
        val expiry = System.currentTimeMillis() - 24L * 60 * 60 * 1000
        directory.listFiles()?.filter { it.isFile && it.name.startsWith("clip-") }
            ?.sortedByDescending { it.lastModified() }
            ?.forEachIndexed { index, file ->
                if (index >= 7 || file.lastModified() < expiry) file.delete()
            }
        val file = File.createTempFile("clip-", suffix, directory)
        file.writeBytes(bytes)
        val uri = FileProvider.getUriForFile(context, context.packageName + ".fileprovider", file)
        return ClipData.newUri(context.contentResolver, "图片", uri)
    }
}
