package cn.findabus.findabus

import android.app.Activity
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import android.util.Base64
import androidx.core.content.FileProvider
import androidx.core.content.pm.PackageInfoCompat
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.security.Signature
import java.security.cert.CertificateFactory
import java.util.concurrent.Executors

/** Only this app's private, versioned update file can be opened. */
@Suppress("DEPRECATION")
class UpdateInstaller(private val activity: Activity, messenger: BinaryMessenger) {
    companion object { const val SOURCES = 407 }
    private val channel = MethodChannel(messenger, "cn.findabus/update")
    private val pm = activity.packageManager
    private val flags = if (Build.VERSION.SDK_INT >= 28) PackageManager.GET_SIGNING_CERTIFICATES
                        else PackageManager.GET_SIGNATURES
    private val installed by lazy { pm.getPackageInfo(activity.packageName, flags) }
    private val folder = File(activity.cacheDir, "updates")
    private val io = Executors.newSingleThreadExecutor()
    private data class Request(val code: Long, val name: String, val result: MethodChannel.Result)
    private var pending: Request? = null
    private var disposed = false

    private fun certificate(info: PackageInfo): ByteArray {
        val signers = if (Build.VERSION.SDK_INT >= 28) info.signingInfo?.apkContentsSigners
                      else info.signatures
        return requireNotNull(signers?.singleOrNull()).toByteArray()
    }

    init {
        channel.setMethodCallHandler { call, result ->
            try {
                when (call.method) {
                    "current" -> result.success(PackageInfoCompat.getLongVersionCode(installed))
                    "folder" -> {
                        folder.mkdirs()
                        result.success(folder.absolutePath)
                    }
                    "verify" -> {
                        val cert = CertificateFactory.getInstance("X.509")
                            .generateCertificate(certificate(installed).inputStream())
                        val checker = Signature.getInstance("SHA256withRSA")
                        checker.initVerify(cert)
                        checker.update(requireNotNull(call.argument<ByteArray>("data")))
                        result.success(checker.verify(Base64.decode(call.argument<String>("signature"), Base64.DEFAULT)))
                    }
                    "install" -> {
                        val code = requireNotNull(call.argument<Number>("code")).toLong()
                        val name = requireNotNull(call.argument<String>("name"))
                        require(code > PackageInfoCompat.getLongVersionCode(installed))
                        check(pending == null)
                        pending = Request(code, name, result)
                        if (allowed()) resumeInstall()
                        else activity.startActivityForResult(
                            Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                                Uri.parse("package:${activity.packageName}")), SOURCES)
                    }
                    else -> result.notImplemented()
                }
            } catch (_: Exception) {
                if (pending?.result === result) pending = null
                result.error("update", "更新服务不可用", null)
            }
        }
    }

    private fun allowed() = Build.VERSION.SDK_INT < 26 || pm.canRequestPackageInstalls()

    fun resumeInstall() {
        val request = pending ?: return
        pending = null
        if (!allowed()) {
            request.result.error("permission", "请允许安装应用后重试", null)
            return
        }
        io.execute {
            val apk = File(folder, "update-${request.code}.apk")
            val valid = runCatching {
                val info = requireNotNull(pm.getPackageArchiveInfo(apk.absolutePath, flags))
                info.packageName == activity.packageName &&
                    info.versionName == request.name &&
                    PackageInfoCompat.getLongVersionCode(info) == request.code &&
                    certificate(installed).contentEquals(certificate(info))
            }.getOrDefault(false)
            activity.runOnUiThread {
                if (disposed) return@runOnUiThread
                if (!valid) {
                    apk.delete()
                    request.result.error("identity", "安装包版本或签名不匹配", null)
                    return@runOnUiThread
                }
                try {
                    val uri = FileProvider.getUriForFile(activity, "${activity.packageName}.updates", apk)
                    activity.startActivity(Intent(Intent.ACTION_VIEW)
                        .setDataAndType(uri, "application/vnd.android.package-archive")
                        .addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION))
                    request.result.success(null)
                } catch (_: Exception) {
                    request.result.error("installer", "无法打开系统安装器", null)
                }
            }
        }
    }

    fun dispose() {
        disposed = true
        pending = null
        io.shutdownNow()
        channel.setMethodCallHandler(null)
    }
}
