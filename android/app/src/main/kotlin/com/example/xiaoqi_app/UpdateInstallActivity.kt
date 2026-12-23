package com.example.xiaoqi_app

import android.app.Activity
import android.app.AlertDialog
import android.content.Intent
import android.content.pm.ApplicationInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.os.Bundle
import android.provider.Settings
import android.widget.Toast
import androidx.core.content.FileProvider
import java.io.File

/** Thin native prompt / hand-off to the system installer for a verified update. */
class UpdateInstallActivity : Activity() {
    companion object {
        const val EXTRA_VERSION_CODE = "versionCode"
        const val EXTRA_VERSION_NAME = "versionName"
        const val EXTRA_PROMPT = "prompt"
        private const val REQUEST_UNKNOWN_SOURCES = 0x5047
    }

    private var expectedCode = 0L
    private var versionName = ""

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        expectedCode = intent.getLongExtra(EXTRA_VERSION_CODE, 0)
        versionName = intent.getStringExtra(EXTRA_VERSION_NAME).orEmpty()
        if (intent.getBooleanExtra(EXTRA_PROMPT, false)) {
            showPrompt()
        } else {
            proceed()
        }
    }

    private fun showPrompt() {
        val label = if (versionName.isEmpty()) "新版本" else "版本 $versionName"
        AlertDialog.Builder(this)
            .setTitle("更新已下载")
            .setMessage("$label 已下载完成，是否立即安装？")
            .setCancelable(false)
            .setNegativeButton("稍后") { _, _ -> finish() }
            .setPositiveButton("立即安装") { _, _ -> proceed() }
            .show()
    }

    private fun proceed() {
        val file = File(cacheDir, "pi-updates/release.apk")
        if (!file.isFile) {
            toast("更新包不存在，请重新检查更新。")
            finish()
            return
        }
        try {
            UpdateApkVerifier.verify(this, file, expectedCode)
        } catch (_: Exception) {
            toast("安装包校验失败，请重新检查更新。")
            finish()
            return
        }
        if (!UpdateApkVerifier.canInstall(this)) {
            try {
                startActivityForResult(
                    Intent(
                        Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                        Uri.parse("package:$packageName"),
                    ),
                    REQUEST_UNKNOWN_SOURCES,
                )
            } catch (_: Exception) {
                toast("无法打开安装权限设置。")
                finish()
            }
            return
        }
        try {
            launchInstaller(file)
        } catch (_: Exception) {
            toast("无法打开系统安装界面。")
            finish()
        }
    }

    @Deprecated("Used for the unknown-source install permission")
    override fun onActivityResult(requestCode: Int, resultCode: Int, data: Intent?) {
        if (requestCode == REQUEST_UNKNOWN_SOURCES) {
            if (UpdateApkVerifier.canInstall(this)) {
                proceed()
            } else {
                toast("需要允许安装未知应用后才能完成更新。")
                finish()
            }
            return
        }
        super.onActivityResult(requestCode, resultCode, data)
    }

    private fun launchInstaller(file: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.fileprovider", file)
        val intent = Intent(Intent.ACTION_INSTALL_PACKAGE)
            .setDataAndType(uri, "application/vnd.android.package-archive")
            .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            .putExtra(Intent.EXTRA_RETURN_RESULT, true)
        val candidate = packageManager
            .queryIntentActivities(intent, PackageManager.MATCH_DEFAULT_ONLY)
            .firstOrNull {
                (it.activityInfo.applicationInfo.flags and ApplicationInfo.FLAG_SYSTEM) != 0
            }
            ?: throw IllegalStateException("No system installer")
        intent.setClassName(candidate.activityInfo.packageName, candidate.activityInfo.name)
        startActivity(intent)
        finish()
    }

    private fun toast(message: String) {
        Toast.makeText(this, message, Toast.LENGTH_LONG).show()
    }
}
