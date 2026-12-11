package com.example.xiaoqi_app

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.concurrent.Executors

@Suppress("DEPRECATION")
internal class AndroidAppUpdate(private val activity: Activity) {
    private val packages = activity.packageManager
    private val worker = Executors.newSingleThreadExecutor()
    private var pending: MethodChannel.Result? = null
    private var closed = false

    fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "device" -> {
                    val installed = packages.getPackageInfo(activity.packageName, 0)
                    result.success(mapOf(
                        "versionCode" to versionCode(installed),
                        "versionName" to installed.versionName,
                        "packageName" to installed.packageName,
                        "sdk" to Build.VERSION.SDK_INT,
                        "abis" to Build.SUPPORTED_ABIS.toList(),
                    ))
                }
                "install" -> {
                    val code = call.argument<Number>("versionCode")?.toLong()
                    require(code != null && code > 0)
                    check(pending == null)
                    pending = result
                    val apk = File(activity.cacheDir, "pi-updates/release.apk")
                    worker.execute {
                        val problem = runCatching { verifyRelease(apk, code) }.exceptionOrNull()
                        activity.runOnUiThread {
                            if (closed) return@runOnUiThread
                            if (problem != null) {
                                fail("invalid_apk", "安装包的应用标识、版本或签名校验失败。")
                            } else {
                                try {
                                    if (needsPermission()) {
                                        val settings = Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                            Uri.parse("package:" + activity.packageName))
                                        activity.startActivityForResult(settings, REQUEST_PERMISSION)
                                    } else {
                                        launchInstaller()
                                    }
                                } catch (_: Exception) {
                                    fail("installer_unavailable", "无法打开系统安装界面。")
                                }
                            }
                        }
                    }
                }
                else -> result.notImplemented()
            }
        } catch (_: Exception) {
            if (pending === result) pending = null
            result.error("update_unavailable", "无法完成此更新操作。", null)
        }
    }

    private fun needsPermission(): Boolean = Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
        !packages.canRequestPackageInstalls()

    private fun verifyRelease(file: File, expectedCode: Long) {
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else PackageManager.GET_SIGNATURES
        val current = packages.getPackageInfo(activity.packageName, flags)
        val archive = requireNotNull(packages.getPackageArchiveInfo(file.absolutePath, flags))
        require(archive.packageName == current.packageName)
        require(versionCode(archive) == expectedCode && expectedCode > versionCode(current))
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.N) {
            require(requireNotNull(archive.applicationInfo).minSdkVersion <= Build.VERSION.SDK_INT)
        }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            val old = requireNotNull(current.signingInfo).apkContentsSigners.toSet()
            val next = requireNotNull(archive.signingInfo)
            require(old.isNotEmpty())
            if (old.size == 1 && !next.hasMultipleSigners()) {
                require(next.signingCertificateHistory.orEmpty().contains(old.single()))
            } else {
                require(old == next.apkContentsSigners.toSet())
            }
        } else {
            val old = current.signatures.orEmpty().toSet()
            require(old.isNotEmpty() && old == archive.signatures.orEmpty().toSet())
        }
    }

    private fun versionCode(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode else info.versionCode.toLong()

    private fun launchInstaller() {
        val file = File(activity.cacheDir, "pi-updates/release.apk")
        val uri = FileProvider.getUriForFile(activity, activity.packageName + ".fileprovider", file)
        val intent = Intent(Intent.ACTION_INSTALL_PACKAGE)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            .putExtra(Intent.EXTRA_RETURN_RESULT, true)
        // A private APK URI is granted exclusively to a system installer.
        val candidate = packages.queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            .firstOrNull { (it.activityInfo.applicationInfo.flags and android.content.pm.ApplicationInfo.FLAG_SYSTEM) != 0 }
            ?: throw IllegalStateException("No system installer")
        intent.setClassName(candidate.activityInfo.packageName, candidate.activityInfo.name)
        activity.startActivityForResult(intent, REQUEST_INSTALL)
    }

    fun onResult(request: Int, resultCode: Int): Boolean {
        when (request) {
            REQUEST_PERMISSION -> if (pending != null) {
                if (needsPermission()) {
                    fail("permission_denied", "请允许 π 安装此来源的应用，或选择稍后。")
                } else {
                    try {
                        launchInstaller()
                    } catch (_: Exception) {
                        fail("installer_unavailable", "无法打开系统安装界面。")
                    }
                }
            }
            REQUEST_INSTALL -> {
                if (resultCode == Activity.RESULT_CANCELED || resultCode == Activity.RESULT_OK) {
                    val callback = pending
                    pending = null
                    callback?.success(resultCode == Activity.RESULT_OK)
                } else {
                    fail("install_failed", "系统未能安装更新，请检查设备存储空间后重试。")
                }
            }
            else -> return false
        }
        return true
    }

    private fun fail(code: String, message: String) {
        val callback = pending
        pending = null
        callback?.error(code, message, null)
    }

    fun close() {
        closed = true
        worker.shutdown()
        fail("activity_closed", "安装流程已关闭。")
    }

    private companion object {
        const val REQUEST_PERMISSION = 0x5041
        const val REQUEST_INSTALL = 0x5042
    }
}
