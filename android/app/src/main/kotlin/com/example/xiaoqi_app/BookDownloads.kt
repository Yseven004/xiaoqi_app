package com.example.xiaoqi_app

import android.content.ContentValues
import android.content.Context
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import android.webkit.MimeTypeMap
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.io.OutputStream
import java.security.MessageDigest
import java.util.Locale
import java.util.concurrent.Executors

/** Publishes verified books and generated attachments off the platform UI thread. */
class BookDownloads(private val context: Context) {
    fun save(call: MethodCall, result: MethodChannel.Result) {
        val sourcePath = call.argument<String>("sourcePath")
        val displayName = call.argument<String>("displayName")
        val format = call.argument<String>("format")
        val hash = call.argument<String>("sha256")
        if (sourcePath == null || displayName == null ||
            format !in setOf("pdf", "epub") || hash?.matches(Regex("[a-f0-9]{64}")) != true
        ) {
            result.error("invalid_book", "下载文件信息无效", null)
            return
        }
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            result.error("downloads_not_supported", "自动保存到系统下载目录需要 Android 10 或更高版本", null)
            return
        }
        worker.execute {
            try {
                val uri = publish(File(sourcePath), displayName, format!!, hash)
                main.post { result.success(uri.toString()) }
            } catch (error: Exception) {
                main.post { result.error("save_download_failed", "保存到系统下载目录失败，请重试", null) }
            }
        }
    }

    fun saveTaskArtifact(call: MethodCall, result: MethodChannel.Result) {
        val key = call.argument<String>("downloadKey")
        val name = call.argument<String>("displayName")
        val bytes = call.argument<ByteArray>("bytes")
        if (key == null || !downloadKey.matches(key) || name == null ||
            name.isBlank() || name == "." || name == ".." ||
            name.endsWith('.') || name != name.trim() || unsafeName.containsMatchIn(name) ||
            name.toByteArray(Charsets.UTF_8).size > 240 || bytes == null ||
            bytes.size > 256 * 1024 * 1024
        ) {
            result.error("invalid_artifact", "下载文件信息无效", null)
            return
        }
        worker.execute {
            try {
                val receipt = knownTaskArtifact(key) ?: publishTaskArtifact(key, name, bytes)
                main.post { result.success(receipt.toString()) }
            } catch (_: Exception) {
                main.post { result.error("save_download_failed", "保存到本地失败，请重试", null) }
            }
        }
    }

    fun isTaskArtifactSaved(call: MethodCall, result: MethodChannel.Result) {
        val key = call.argument<String>("downloadKey")
        if (key == null || !downloadKey.matches(key)) {
            result.success(false)
            return
        }
        worker.execute {
            val exists = runCatching { knownTaskArtifact(key) != null }.getOrDefault(false)
            main.post { result.success(exists) }
        }
    }

    @android.annotation.TargetApi(Build.VERSION_CODES.Q)
    private fun publish(source: File, displayName: String, format: String, hash: String): Uri {
        val file = source.canonicalFile
        // The channel accepts only the app's verified private copy, never arbitrary paths.
        require(file.path.startsWith(context.dataDir.canonicalPath + File.separator))
        require(file.isFile && file.length() in 129..(256L * 1024 * 1024))
        val expectedLength = file.length()
        val resolver = context.contentResolver
        val saved = context.getSharedPreferences("book_downloads", Context.MODE_PRIVATE)
        val key = "$hash.$format"
        val previous = saved.getString(key, null)
        if (previous != null) {
            try {
                val uri = Uri.parse(previous)
                if (uri.scheme == "content" && uri.authority == MediaStore.AUTHORITY &&
                    resolver.query(uri, arrayOf(MediaStore.Downloads.RELATIVE_PATH), null, null, null)?.use { cursor ->
                        cursor.moveToFirst() && cursor.getString(0)?.trimEnd('/') == "${Environment.DIRECTORY_DOWNLOADS}/小栖"
                    } == true &&
                    resolver.openInputStream(uri)?.use { stream ->
                        val digest = MessageDigest.getInstance("SHA-256")
                        val buffer = ByteArray(64 * 1024)
                        var count = 0L
                        var size = stream.read(buffer)
                        while (size >= 0) {
                            count += size
                            if (count > expectedLength) return@use false
                            digest.update(buffer, 0, size)
                            size = stream.read(buffer)
                        }
                        count == expectedLength && digest.digest().hex() == hash
                    } == true
                ) return uri
            } catch (_: Exception) {
                // Deleted or changed public files are safely recreated on an explicit retry.
            }
            saved.edit().remove(key).apply()
        }
        val name = safeName(displayName, format)
        val mimeType = if (format == "pdf") "application/pdf" else "application/epub+zip"
        val uri = publishInDownloads(name, mimeType) { output ->
            val digest = MessageDigest.getInstance("SHA-256")
            var copied = 0L
            file.inputStream().use { input ->
                val buffer = ByteArray(64 * 1024)
                var size = input.read(buffer)
                while (size >= 0) {
                    copied += size
                    check(copied <= expectedLength)
                    digest.update(buffer, 0, size)
                    output.write(buffer, 0, size)
                    size = input.read(buffer)
                }
            }
            check(copied == expectedLength && digest.digest().hex() == hash)
        }
        saved.edit().putString(key, uri.toString()).commit()
        return uri
    }

    private fun publishTaskArtifact(key: String, name: String, bytes: ByteArray): Uri {
        val uri = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            val extension = name.substringAfterLast('.', "").lowercase(Locale.ROOT)
            val mime = MimeTypeMap.getSingleton().getMimeTypeFromExtension(extension)
                ?: "application/octet-stream"
            publishInDownloads(name, mime) { output -> output.write(bytes) }
        } else {
            Uri.fromFile(publishInAppDownloads(name, bytes))
        }
        if (!taskArtifactReceipts.edit().putString(key, uri.toString()).commit()) {
            // The durable receipt is required for a subsequent reopen to reflect the save.
            runCatching {
                if (uri.scheme == "content") context.contentResolver.delete(uri, null, null)
                else uri.path?.let { File(it).delete() }
            }
            error("Could not record saved attachment")
        }
        return uri
    }

    private val taskArtifactReceipts
        get() = context.getSharedPreferences("task_artifact_downloads", Context.MODE_PRIVATE)

    private fun knownTaskArtifact(key: String): Uri? {
        val saved = taskArtifactReceipts
        val receipt = saved.getString(key, null) ?: return null
        val uri = Uri.parse(receipt)
        val accessible = try {
            when (uri.scheme) {
                "content" -> Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q &&
                    isInPublicDownloads(uri) &&
                    context.contentResolver.openFileDescriptor(uri, "r")?.use { true } == true
                "file" -> uri.path?.let {
                    val file = File(it).canonicalFile
                    file.parentFile == appDownloads().canonicalFile && file.isFile && file.canRead()
                } == true
                else -> false
            }
        } catch (_: Exception) {
            false
        }
        if (accessible) return uri
        saved.edit().remove(key).apply()
        return null
    }

    @android.annotation.TargetApi(Build.VERSION_CODES.Q)
    private fun isInPublicDownloads(uri: Uri): Boolean = uri.authority == MediaStore.AUTHORITY &&
        context.contentResolver.query(uri, arrayOf(MediaStore.Downloads.RELATIVE_PATH), null, null, null)
            ?.use { cursor -> cursor.moveToFirst() && cursor.getString(0)?.trimEnd('/') == downloadsPath } == true

    private fun appDownloads(): File = File(
        context.getExternalFilesDir(Environment.DIRECTORY_DOWNLOADS)
            ?: File(context.filesDir, Environment.DIRECTORY_DOWNLOADS),
        "小栖",
    )

    private fun publishInAppDownloads(name: String, bytes: ByteArray): File {
        val directory = appDownloads()
        check(directory.isDirectory || directory.mkdirs())
        val staging = File.createTempFile(".xiaoqi-download-", ".tmp", directory)
        try {
            staging.outputStream().use { output ->
                output.write(bytes)
                output.fd.sync()
            }
            val dot = name.lastIndexOf('.').takeIf { it > 0 } ?: name.length
            val stem = name.substring(0, dot)
            val extension = name.substring(dot)
            var target = File(directory, name)
            var suffix = 1
            // The directory is app-owned and every publication uses the same worker.
            while (target.exists()) target = File(directory, "$stem (${suffix++})$extension")
            check(staging.renameTo(target))
            return target
        } finally {
            staging.delete()
        }
    }

    @android.annotation.TargetApi(Build.VERSION_CODES.Q)
    private fun publishInDownloads(name: String, mimeType: String, write: (OutputStream) -> Unit): Uri {
        val resolver = context.contentResolver
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, name)
            put(MediaStore.Downloads.MIME_TYPE, mimeType)
            put(MediaStore.Downloads.RELATIVE_PATH, downloadsPath)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = checkNotNull(resolver.insert(
            MediaStore.Downloads.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values,
        ))
        var published = false
        try {
            checkNotNull(resolver.openOutputStream(uri, "w")).use { output ->
                write(output)
                output.flush()
            }
            check(resolver.update(uri, ContentValues().apply {
                put(MediaStore.Downloads.IS_PENDING, 0)
            }, null, null) == 1)
            published = true
            return uri
        } finally {
            if (!published) resolver.delete(uri, null, null)
        }
    }

    private fun safeName(name: String, format: String): String {
        var stem = name.trim()
        if (stem.endsWith(".$format", ignoreCase = true)) stem = stem.dropLast(format.length + 1)
        stem = stem.replace(unsafeName, "_").trim('.', ' ')
        val limited = StringBuilder()
        var bytes = 0
        val points = stem.codePoints().iterator()
        while (points.hasNext()) {
            val character = String(Character.toChars(points.nextInt()))
            bytes += character.toByteArray(Charsets.UTF_8).size
            if (bytes > 180) break
            limited.append(character)
        }
        stem = limited.toString().trim('.', ' ')
        if (stem.isEmpty()) stem = "电子书"
        return "$stem.$format"
    }

    private fun ByteArray.hex() = joinToString("") { "%02x".format(it.toInt() and 0xff) }

    companion object {
        private val downloadsPath = "${Environment.DIRECTORY_DOWNLOADS}/小栖"
        private val downloadKey = Regex("[a-f0-9]{64}")
        private val unsafeName = Regex("[\\x00-\\x1f\\x7f/\\\\:*?\"<>|]")
        private val worker = Executors.newSingleThreadExecutor()
        private val main = Handler(Looper.getMainLooper())
    }
}
