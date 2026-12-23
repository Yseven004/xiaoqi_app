package com.example.xiaoqi_app

import android.content.Context
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.os.Build
import java.io.File

/** Shared APK verification used by background downloads and the install prompt. */
internal object UpdateApkVerifier {
    fun versionCode(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.longVersionCode
        } else {
            @Suppress("DEPRECATION")
            info.versionCode.toLong()
        }

    fun verify(context: Context, file: File, expectedCode: Long) {
        val flags = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }
        val packages = context.packageManager
        val current = packages.getPackageInfo(context.packageName, flags)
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

    fun canInstall(context: Context): Boolean =
        Build.VERSION.SDK_INT < Build.VERSION_CODES.O ||
            context.packageManager.canRequestPackageInstalls()
}
