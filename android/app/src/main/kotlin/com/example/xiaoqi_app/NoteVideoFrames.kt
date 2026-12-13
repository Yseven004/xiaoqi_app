package com.example.xiaoqi_app

import android.content.Context
import android.graphics.Bitmap
import android.media.MediaMetadataRetriever
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.StandardMethodCodec
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileInputStream
import kotlin.math.max

/** Only read app-owned notebook attachments via a local descriptor. */
internal object NoteVideoFrames {
    fun register(context: Context, messenger: BinaryMessenger) {
        val root = context.filesDir.canonicalFile
        MethodChannel(
            messenger, "pi/note_video_frames", StandardMethodCodec.INSTANCE,
            messenger.makeBackgroundTaskQueue(),
        ).setMethodCallHandler { call, result ->
            if (call.method != "duration" && call.method != "frame") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            try {
                val path = requireNotNull(call.argument<String>("path"))
                val file = File(path).canonicalFile
                require(file.isFile && file.startsWith(root) &&
                    file.relativeTo(root).parentFile?.path?.split(File.separator)?.contains("note_attachments") == true)
                val reader = MediaMetadataRetriever()
                try {
                    FileInputStream(file).use { reader.setDataSource(it.fd) }
                    val duration = requireNotNull(reader.extractMetadata(
                        MediaMetadataRetriever.METADATA_KEY_DURATION
                    )?.toLongOrNull())
                    require(duration > 0)
                    if (call.method == "duration") {
                        result.success(duration)
                    } else {
                        val time = requireNotNull(call.argument<Number>("ms")).toLong()
                        require(time in 0 until duration)
                        result.success(jpeg(reader, time * 1000L))
                    }
                } finally {
                    runCatching { reader.release() }
                }
            } catch (_: Exception) {
                result.error("video_unavailable", "无法读取本机视频画面", null)
            }
        }
    }

    private fun jpeg(reader: MediaMetadataRetriever, timeUs: Long): ByteArray {
        val width = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_WIDTH)?.toIntOrNull() ?: 0
        val height = reader.extractMetadata(MediaMetadataRetriever.METADATA_KEY_VIDEO_HEIGHT)?.toIntOrNull() ?: 0
        val scale = 1200.0 / max(width, height).coerceAtLeast(1200)
        val option = MediaMetadataRetriever.OPTION_CLOSEST
        val bitmap = requireNotNull(
            if (Build.VERSION.SDK_INT >= 27 && width > 0 && height > 0)
                reader.getScaledFrameAtTime(timeUs, option, max(1, (width * scale).toInt()), max(1, (height * scale).toInt()))
            else reader.getFrameAtTime(timeUs, option)
        )
        try {
            val ratio = 1200.0 / max(bitmap.width, bitmap.height).coerceAtLeast(1200)
            val frame = if (ratio == 1.0) bitmap else Bitmap.createScaledBitmap(
                bitmap, max(1, (bitmap.width * ratio).toInt()), max(1, (bitmap.height * ratio).toInt()), true
            )
            try {
                val output = ByteArrayOutputStream()
                check(frame.compress(Bitmap.CompressFormat.JPEG, 85, output))
                return output.toByteArray()
            } finally {
                if (frame !== bitmap) frame.recycle()
            }
        } finally {
            bitmap.recycle()
        }
    }
}
