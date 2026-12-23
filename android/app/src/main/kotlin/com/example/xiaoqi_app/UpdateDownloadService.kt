package com.example.xiaoqi_app

import android.app.Notification
import android.app.NotificationChannel
import android.app.NotificationManager
import android.app.PendingIntent
import android.app.Service
import android.content.Context
import android.content.Intent
import android.content.pm.ServiceInfo
import android.os.Build
import android.os.Handler
import android.os.IBinder
import android.os.Looper
import android.os.PowerManager
import android.os.SystemClock
import androidx.core.app.NotificationCompat
import java.io.File
import java.io.FileOutputStream
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL
import java.security.MessageDigest
import java.util.concurrent.atomic.AtomicBoolean

internal object AppVisibility {
    @Volatile
    var foreground: Boolean = false
}

internal object UpdateDownloadState {
    @Volatile
    var state: String = "idle"
    @Volatile
    var versionCode: Long = 0
    @Volatile
    var versionName: String = ""
    @Volatile
    var percent: Int = 0
    @Volatile
    var message: String = ""
}

internal data class UpdateDownloadRequest(
    val url: String,
    val size: Long,
    val sha256: String,
    val versionCode: Long,
    val versionName: String,
)

private class UpdateValidationException(message: String) : Exception(message)

/**
 * Downloads an update in a foreground service so the user can leave the app or
 * lock the screen. The APK is verified before an install notification (or an
 * in-app prompt when π is visible) is offered.
 */
class UpdateDownloadService : Service() {
    companion object {
        private const val PREFS = "pi_update_download"
        private const val KEY_READY_VERSION = "ready_version"

        private const val CHANNEL_PROGRESS = "xiaoqi_update_progress"
        private const val CHANNEL_READY = "xiaoqi_update_ready"
        private const val CHANNEL_FAILED = "xiaoqi_update_failed"
        private const val NOTIFY_PROGRESS = 0x5040
        private const val NOTIFY_READY = 0x5041
        private const val NOTIFY_FAILED = 0x5042

        private const val ACTION_START = "com.example.xiaoqi_app.action.START_UPDATE_DOWNLOAD"
        private const val ACTION_CANCEL = "com.example.xiaoqi_app.action.CANCEL_UPDATE_DOWNLOAD"
        private const val EXTRA_URL = "url"
        private const val EXTRA_SIZE = "size"
        private const val EXTRA_SHA256 = "sha256"
        private const val EXTRA_VERSION_CODE = "versionCode"
        private const val EXTRA_VERSION_NAME = "versionName"

        private const val REQUEST_OPEN_APP = 0x5043
        private const val REQUEST_INSTALL = 0x5044
        private const val REQUEST_CANCEL = 0x5045
        private const val REQUEST_RETRY = 0x5046

        private val pendingIntentFlags =
            PendingIntent.FLAG_UPDATE_CURRENT or PendingIntent.FLAG_IMMUTABLE

        internal fun start(context: Context, request: UpdateDownloadRequest) {
            val intent = startIntent(context, request)
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
                context.startForegroundService(intent)
            } else {
                context.startService(intent)
            }
        }

        fun clearReadyNotificationIfInstalled(context: Context) {
            val prefs = context.getSharedPreferences(PREFS, Context.MODE_PRIVATE)
            val readyVersion = prefs.getLong(KEY_READY_VERSION, -1)
            if (readyVersion <= 0) return
            val installedVersion = runCatching {
                UpdateApkVerifier.versionCode(
                    context.packageManager.getPackageInfo(context.packageName, 0),
                )
            }.getOrNull() ?: return
            if (installedVersion < readyVersion) return
            val manager = context.getSystemService(NotificationManager::class.java)
            manager.cancel(NOTIFY_READY)
            manager.cancel(NOTIFY_FAILED)
            manager.cancel(NOTIFY_PROGRESS)
            prefs.edit().remove(KEY_READY_VERSION).apply()
            File(File(context.cacheDir, "pi-updates"), "release.apk").delete()
            UpdateDownloadState.state = "idle"
        }

        private fun startIntent(context: Context, request: UpdateDownloadRequest): Intent =
            Intent(context, UpdateDownloadService::class.java).apply {
                action = ACTION_START
                putExtra(EXTRA_URL, request.url)
                putExtra(EXTRA_SIZE, request.size)
                putExtra(EXTRA_SHA256, request.sha256)
                putExtra(EXTRA_VERSION_CODE, request.versionCode)
                putExtra(EXTRA_VERSION_NAME, request.versionName)
            }
    }

    private val active = AtomicBoolean(false)
    private val mainHandler = Handler(Looper.getMainLooper())
    @Volatile
    private var cancelled = false
    private var thread: Thread? = null
    private var connection: HttpURLConnection? = null
    private var wakeLock: PowerManager.WakeLock? = null

    private val notifications: NotificationManager
        get() = getSystemService(NotificationManager::class.java)

    override fun onCreate() {
        super.onCreate()
        createChannels()
    }

    override fun onBind(intent: Intent?): IBinder? = null

    override fun onDestroy() {
        cancelled = true
        connection?.disconnect()
        thread?.interrupt()
        releaseWakeLock()
        super.onDestroy()
    }

    override fun onStartCommand(intent: Intent?, flags: Int, startId: Int): Int {
        if (intent?.action == ACTION_CANCEL) {
            cancelDownload()
            return START_NOT_STICKY
        }
        val request = parseRequest(intent)
        if (request == null) {
            stopSelf()
            return START_NOT_STICKY
        }
        if (!active.compareAndSet(false, true)) return START_NOT_STICKY
        cancelled = false
        notifications.cancel(NOTIFY_FAILED)
        notifications.cancel(NOTIFY_READY)
        getSharedPreferences(PREFS, MODE_PRIVATE).edit().remove(KEY_READY_VERSION).apply()
        UpdateDownloadState.state = "downloading"
        UpdateDownloadState.versionCode = request.versionCode
        UpdateDownloadState.versionName = request.versionName
        UpdateDownloadState.percent = 0
        UpdateDownloadState.message = ""
        val initial = progressNotification(0, "准备下载…", indeterminate = true)
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            startForeground(
                NOTIFY_PROGRESS,
                initial,
                ServiceInfo.FOREGROUND_SERVICE_TYPE_DATA_SYNC,
            )
        } else {
            startForeground(NOTIFY_PROGRESS, initial)
        }
        acquireWakeLock()
        thread = Thread({ download(request) }, "xiaoqi-update-download").also { it.start() }
        return START_NOT_STICKY
    }

    private fun cancelDownload() {
        cancelled = true
        connection?.disconnect()
        thread?.interrupt()
        File(cacheDir, "pi-updates/release.apk.part").delete()
        UpdateDownloadState.state = "idle"
        UpdateDownloadState.message = ""
        notifications.cancel(NOTIFY_PROGRESS)
        notifications.cancel(NOTIFY_READY)
        notifications.cancel(NOTIFY_FAILED)
        stopForeground(STOP_FOREGROUND_REMOVE)
        releaseWakeLock()
        active.set(false)
        stopSelf()
    }

    private fun parseRequest(intent: Intent?): UpdateDownloadRequest? {
        if (intent == null) return null
        val url = intent.getStringExtra(EXTRA_URL) ?: return null
        val size = intent.getLongExtra(EXTRA_SIZE, 0)
        val sha256 = intent.getStringExtra(EXTRA_SHA256) ?: return null
        val versionCode = intent.getLongExtra(EXTRA_VERSION_CODE, 0)
        val versionName = intent.getStringExtra(EXTRA_VERSION_NAME).orEmpty()
        if (!url.startsWith("https://") ||
            size <= 0 ||
            !Regex("^[a-fA-F0-9]{64}$").matches(sha256) ||
            versionCode <= 0
        ) {
            return null
        }
        return UpdateDownloadRequest(url, size, sha256.lowercase(), versionCode, versionName)
    }

    private fun download(request: UpdateDownloadRequest) {
        val directory = File(cacheDir, "pi-updates").apply { mkdirs() }
        val target = File(directory, "release.apk")
        val part = File(directory, "release.apk.part")
        try {
            if (target.exists() && matches(target, request)) {
                finishReady(request)
                return
            }
            target.delete()
            var existing = if (part.exists()) part.length() else 0L
            if (existing > request.size) {
                part.delete()
                existing = 0
            }
            if (existing == request.size) {
                if (verifyPart(part, request)) {
                    finishFromPart(part, target, request)
                    return
                }
                part.delete()
                existing = 0
            }
            val conn = (URL(request.url).openConnection() as HttpURLConnection).apply {
                connectTimeout = 20_000
                readTimeout = 30_000
                instanceFollowRedirects = false
                setRequestProperty("User-Agent", "xiaoqi-app-updater/1.0")
                setRequestProperty("Accept-Encoding", "identity")
                if (existing > 0) setRequestProperty("Range", "bytes=$existing-")
            }
            connection = conn
            val code = conn.responseCode
            val append: Boolean
            when (code) {
                HttpURLConnection.HTTP_OK -> {
                    if (existing > 0) existing = 0
                    append = false
                }
                HttpURLConnection.HTTP_PARTIAL -> {
                    if (existing <= 0) throw IOException("服务器返回了无效的断点续传响应。")
                    append = true
                }
                else -> throw IOException("服务器返回 HTTP $code。")
            }
            if (cancelled) throw IOException("下载已取消。")
            val expectedBody = request.size - existing
            val contentLength = conn.contentLengthLong
            if (contentLength >= 0 && contentLength != expectedBody) {
                throw UpdateValidationException("安装包大小校验失败。")
            }
            var downloaded = existing
            var lastNotify = 0L
            var lastPercent = -1
            conn.inputStream.use { input ->
                FileOutputStream(part, append).use { output ->
                    val buffer = ByteArray(64 * 1024)
                    while (true) {
                        if (cancelled) throw IOException("下载已取消。")
                        val count = input.read(buffer)
                        if (count < 0) break
                        output.write(buffer, 0, count)
                        downloaded += count
                        if (downloaded > request.size) {
                            throw UpdateValidationException("安装包大小校验失败。")
                        }
                        val percent = ((downloaded * 100) / request.size).toInt()
                        val now = SystemClock.elapsedRealtime()
                        if ((percent != lastPercent || now - lastNotify > 1_000) &&
                            now - lastNotify > 150
                        ) {
                            lastNotify = now
                            lastPercent = percent
                            UpdateDownloadState.percent = percent
                            updateProgress(percent, "${downloaded / 1_000_000} / ${request.size / 1_000_000} MB")
                        }
                    }
                }
            }
            if (downloaded != request.size) {
                throw UpdateValidationException("安装包大小校验失败。")
            }
            updateProgress(100, "正在校验安装包…")
            UpdateDownloadState.message = "正在校验安装包…"
            if (cancelled) throw IOException("下载已取消。")
            if (sha256(part) != request.sha256) {
                part.delete()
                throw UpdateValidationException("安装包校验失败，请重新下载。")
            }
            finishFromPart(part, target, request)
        } catch (_: IOException) {
            if (!cancelled) {
                mainHandler.post { finishFailed(request, "下载中断，请检查网络后重试。") }
            }
        } catch (error: UpdateValidationException) {
            if (!cancelled) {
                mainHandler.post { finishFailed(request, error.message ?: "安装包校验失败。") }
            }
        } catch (_: Exception) {
            if (!cancelled) {
                mainHandler.post { finishFailed(request, "更新下载失败，请稍后重试。") }
            }
        } finally {
            connection = null
        }
    }

    private fun finishFromPart(part: File, target: File, request: UpdateDownloadRequest) {
        target.delete()
        if (!part.renameTo(target)) throw IOException("无法保存安装包。")
        if (cancelled) {
            target.delete()
            throw IOException("下载已取消。")
        }
        try {
            UpdateApkVerifier.verify(this, target, request.versionCode)
        } catch (_: Exception) {
            target.delete()
            throw UpdateValidationException("安装包的应用标识、版本或签名校验失败。")
        }
        finishReady(request)
    }

    private fun verifyPart(part: File, request: UpdateDownloadRequest): Boolean {
        if (part.length() != request.size) return false
        if (sha256(part) != request.sha256) return false
        return runCatching {
            val archive = packageManager.getPackageArchiveInfo(
                part.absolutePath,
                android.content.pm.PackageManager.GET_SIGNING_CERTIFICATES,
            )
            archive?.packageName == packageName
        }.getOrDefault(false)
    }

    private fun matches(file: File, request: UpdateDownloadRequest): Boolean =
        runCatching {
            file.length() == request.size &&
                sha256(file) == request.sha256 &&
                UpdateApkVerifier.verify(this, file, request.versionCode).let { true }
        }.getOrDefault(false)

    private fun sha256(file: File): String {
        val digest = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { input ->
            val buffer = ByteArray(64 * 1024)
            while (true) {
                val count = input.read(buffer)
                if (count < 0) break
                digest.update(buffer, 0, count)
            }
        }
        return digest.digest().joinToString("") { "%02x".format(it) }
    }

    private fun finishReady(request: UpdateDownloadRequest) {
        if (cancelled) return
        UpdateDownloadState.state = "ready"
        UpdateDownloadState.versionCode = request.versionCode
        UpdateDownloadState.versionName = request.versionName
        UpdateDownloadState.percent = 100
        UpdateDownloadState.message = ""
        getSharedPreferences(PREFS, MODE_PRIVATE)
            .edit()
            .putLong(KEY_READY_VERSION, request.versionCode)
            .apply()
        releaseWakeLock()
        active.set(false)
        mainHandler.post {
            notifications.cancel(NOTIFY_PROGRESS)
            stopForeground(STOP_FOREGROUND_REMOVE)
            postReadyNotification(request)
            if (AppVisibility.foreground && isScreenInteractive()) {
                val prompt = Intent(this, UpdateInstallActivity::class.java).apply {
                    putExtra(UpdateInstallActivity.EXTRA_VERSION_CODE, request.versionCode)
                    putExtra(UpdateInstallActivity.EXTRA_VERSION_NAME, request.versionName)
                    putExtra(UpdateInstallActivity.EXTRA_PROMPT, true)
                    addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
                }
                runCatching { startActivity(prompt) }
            }
            stopSelf()
        }
    }

    private fun finishFailed(request: UpdateDownloadRequest, message: String) {
        if (cancelled) return
        UpdateDownloadState.state = "failed"
        UpdateDownloadState.message = message
        releaseWakeLock()
        active.set(false)
        mainHandler.post {
            notifications.cancel(NOTIFY_PROGRESS)
            stopForeground(STOP_FOREGROUND_REMOVE)
            postFailureNotification(request, message)
            stopSelf()
        }
    }

    private fun updateProgress(percent: Int, text: String) {
        notifications.notify(NOTIFY_PROGRESS, progressNotification(percent, text, false))
    }

    private fun progressNotification(
        percent: Int,
        text: String,
        indeterminate: Boolean,
    ): Notification {
        val builder = NotificationCompat.Builder(this, CHANNEL_PROGRESS)
            .setSmallIcon(R.drawable.ic_update_notification)
            .setContentTitle("正在下载 π 更新")
            .setContentText(text)
            .setOngoing(true)
            .setOnlyAlertOnce(true)
            .setSilent(true)
            .setPriority(NotificationCompat.PRIORITY_LOW)
            .setCategory(NotificationCompat.CATEGORY_PROGRESS)
            .setContentIntent(openAppIntent())
            .addAction(0, "取消", cancelIntent())
        if (indeterminate) {
            builder.setProgress(0, 0, true)
        } else {
            builder.setProgress(100, percent.coerceIn(0, 100), false)
        }
        return builder.build()
    }

    private fun postReadyNotification(request: UpdateDownloadRequest) {
        val install = Intent(this, UpdateInstallActivity::class.java).apply {
            putExtra(UpdateInstallActivity.EXTRA_VERSION_CODE, request.versionCode)
            putExtra(UpdateInstallActivity.EXTRA_VERSION_NAME, request.versionName)
            putExtra(UpdateInstallActivity.EXTRA_PROMPT, false)
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK or Intent.FLAG_ACTIVITY_CLEAR_TOP)
        }
        val click = PendingIntent.getActivity(this, REQUEST_INSTALL, install, pendingIntentFlags)
        val notification = NotificationCompat.Builder(this, CHANNEL_READY)
            .setSmallIcon(R.drawable.ic_update_notification)
            .setContentTitle("π 更新已下载")
            .setContentText("版本 ${request.versionName} 已下载，点此安装")
            // Keep the install entry available for a retry if the user backs
            // out of the system installer. The next app launch clears it once
            // the installed version catches up.
            .setAutoCancel(false)
            .setPriority(NotificationCompat.PRIORITY_HIGH)
            .setCategory(NotificationCompat.CATEGORY_STATUS)
            .setContentIntent(click)
            .build()
        notifications.notify(NOTIFY_READY, notification)
    }

    private fun postFailureNotification(request: UpdateDownloadRequest, message: String) {
        val retry = startIntent(this, request)
        val retryIntent = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O) {
            PendingIntent.getForegroundService(this, REQUEST_RETRY, retry, pendingIntentFlags)
        } else {
            PendingIntent.getService(this, REQUEST_RETRY, retry, pendingIntentFlags)
        }
        val notification = NotificationCompat.Builder(this, CHANNEL_FAILED)
            .setSmallIcon(R.drawable.ic_update_notification)
            .setContentTitle("π 更新下载失败")
            .setContentText(message)
            .setAutoCancel(true)
            .setPriority(NotificationCompat.PRIORITY_DEFAULT)
            .setContentIntent(openAppIntent())
            .addAction(0, "重试", retryIntent)
            .build()
        notifications.notify(NOTIFY_FAILED, notification)
    }

    private fun openAppIntent(): PendingIntent {
        val intent = Intent(this, MainActivity::class.java).apply {
            flags = Intent.FLAG_ACTIVITY_SINGLE_TOP or Intent.FLAG_ACTIVITY_CLEAR_TOP
        }
        return PendingIntent.getActivity(this, REQUEST_OPEN_APP, intent, pendingIntentFlags)
    }

    private fun cancelIntent(): PendingIntent {
        val intent = Intent(this, UpdateDownloadService::class.java).apply {
            action = ACTION_CANCEL
        }
        return PendingIntent.getService(this, REQUEST_CANCEL, intent, pendingIntentFlags)
    }

    private fun isScreenInteractive(): Boolean {
        val power = getSystemService(PowerManager::class.java)
        return power?.isInteractive == true
    }

    private fun createChannels() {
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.O) return
        val progress = NotificationChannel(
            CHANNEL_PROGRESS,
            "更新下载",
            NotificationManager.IMPORTANCE_LOW,
        ).apply {
            description = "显示应用更新下载进度"
            setShowBadge(false)
        }
        val ready = NotificationChannel(
            CHANNEL_READY,
            "更新安装",
            NotificationManager.IMPORTANCE_HIGH,
        ).apply {
            description = "更新下载完成后提示安装"
        }
        val failed = NotificationChannel(
            CHANNEL_FAILED,
            "更新失败",
            NotificationManager.IMPORTANCE_DEFAULT,
        ).apply {
            description = "应用更新下载失败时提示"
        }
        notifications.createNotificationChannel(progress)
        notifications.createNotificationChannel(ready)
        notifications.createNotificationChannel(failed)
    }

    private fun acquireWakeLock() {
        releaseWakeLock()
        val power = getSystemService(PowerManager::class.java) ?: return
        val lock = power.newWakeLock(
            PowerManager.PARTIAL_WAKE_LOCK,
            "xiaoqi:update-download",
        )
        lock.setReferenceCounted(false)
        lock.acquire(30 * 60 * 1000L)
        wakeLock = lock
    }

    private fun releaseWakeLock() {
        val lock = wakeLock ?: return
        wakeLock = null
        runCatching { if (lock.isHeld) lock.release() }
    }
}
