package com.example.xiaoqi_app

import android.app.Activity
import android.content.Intent
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

/** Android's document picker can write to a cloud provider as well as local storage. */
internal class AccountBackupDocument(private val activity: Activity) {
    private var pending: MethodChannel.Result? = null
    private var source: File? = null
    private val worker = Executors.newSingleThreadExecutor()
    private val request = 47618

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != "save") { result.notImplemented(); return }
        try {
            check(pending == null)
            val file = File(requireNotNull(call.argument<String>("path"))).canonicalFile
            require(file.parentFile?.parentFile == activity.cacheDir.canonicalFile)
            require(file.parentFile?.name?.startsWith("pi-backup-") == true && file.name == "backup.zip" && file.isFile)
            pending = result
            source = file
            val intent = Intent(Intent.ACTION_CREATE_DOCUMENT).apply {
                addCategory(Intent.CATEGORY_OPENABLE)
                type = "application/zip"
                putExtra(Intent.EXTRA_TITLE, "π-学习资料备份.zip")
            }
            activity.startActivityForResult(intent, request)
        } catch (error: Exception) {
            if (pending === result) { pending = null; source = null }
            result.error("backup_save", error.localizedMessage, null)
        }
    }

    fun onResult(code: Int, status: Int, data: Intent?): Boolean {
        if (code != request) return false
        val result = pending ?: return true
        val file = source ?: return true
        val uri = data?.data
        if (status != Activity.RESULT_OK || uri == null) {
            pending = null; source = null; result.success(false); return true
        }
        worker.execute {
            val resolver = activity.contentResolver
            val failure = runCatching {
                require(uri.scheme == "content")
                requireNotNull(resolver.openOutputStream(uri, "wt")).use { output ->
                    file.inputStream().use { input -> check(input.copyTo(output) == file.length()) }
                }
            }.exceptionOrNull()
            activity.runOnUiThread {
                if (pending !== result) return@runOnUiThread
                pending = null; source = null
                if (failure == null) result.success(true)
                else result.error("backup_save", failure.localizedMessage, null)
            }
        }
        return true
    }

    fun close() {
        pending?.error("backup_interrupted", "备份导出已中断", null)
        pending = null; source = null; worker.shutdown()
    }
}
