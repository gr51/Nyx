// 应用内更新安装通道：把 Flutter 下载到私有目录的 APK 通过 FileProvider 交给系统安装器。
package app.nyx.nyx

import android.app.Activity
import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.content.pm.PackageInfo
import android.content.pm.PackageManager
import android.content.pm.Signature
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.core.content.FileProvider
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.embedding.engine.plugins.activity.ActivityAware
import io.flutter.embedding.engine.plugins.activity.ActivityPluginBinding
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.util.zip.ZipFile
import kotlin.concurrent.thread

class AppUpdateInstaller : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var activity: Activity? = null
    private var validationId = 0
    private var preparedApk: File? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onAttachedToActivity(binding: ActivityPluginBinding) {
        activity = binding.activity
    }

    override fun onReattachedToActivityForConfigChanges(binding: ActivityPluginBinding) {
        onAttachedToActivity(binding)
    }

    override fun onDetachedFromActivityForConfigChanges() {
        onDetachedFromActivity()
    }

    override fun onDetachedFromActivity() {
        activity = null
        validationId++
        preparedApk = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        val host = activity
        if (host == null || host.isFinishing || host.isDestroyed) {
            result.error("no_activity", "当前没有可用的界面", null)
            return
        }
        if (call.method == METHOD_INSTALLED_VERSION) {
            val installed = runCatching { packageInfo(host, 0) }.getOrNull()
            if (installed == null) {
                result.error("version_unavailable", "无法读取当前安装包版本", null)
            } else {
                result.success(
                    mapOf(
                        "versionName" to installed.versionName,
                        "versionCode" to versionCode(installed),
                    ),
                )
            }
            return
        }
        if (call.method == METHOD_VALIDATE) {
            val path = call.argument<String>("path")?.trim().orEmpty()
            val expectedVersion = call.argument<String>("expectedVersion")?.trim().orEmpty()
            if (path.isEmpty() || expectedVersion.isEmpty()) {
                result.error("bad_args", "安装包路径或版本为空", null)
                return
            }
            val id = ++validationId
            preparedApk = null
            val apk = File(path)
            val context = host.applicationContext
            thread(name = "NyxApkValidation") {
                val error = try {
                    validateApk(context, apk, expectedVersion)
                } catch (error: Exception) {
                    "安装包验证失败"
                }
                host.runOnUiThread {
                    if (activity !== host || validationId != id || host.isFinishing || host.isDestroyed) {
                        result.error("expired", "安装请求已过期，请重试", null)
                    } else if (error != null) {
                        result.error("invalid_apk", error, null)
                    } else {
                        preparedApk = apk
                        result.success(id)
                    }
                }
            }
            return
        }
        if (call.method != METHOD_INSTALL) {
            result.notImplemented()
            return
        }
        val apk = preparedApk
        if (apk == null || call.argument<Int>("validation") != validationId) {
            result.error("expired", "安装请求已过期，请重试", null)
            return
        }
        preparedApk = null
        try {
            if (!apk.isFile) {
                result.error("not_found", "安装包文件不存在", null)
                return
            }
            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O &&
                !host.packageManager.canRequestPackageInstalls()
            ) {
                val intent = Intent(
                    Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES,
                    Uri.parse("package:${host.packageName}"),
                ).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                host.startActivity(intent)
                result.error("need_permission", "请先允许安装未知来源应用后重试", null)
                return
            }
            val contentUri = FileProvider.getUriForFile(
                host,
                "${host.packageName}.update.provider",
                apk,
            )
            val install = Intent(Intent.ACTION_VIEW).apply {
                setDataAndType(contentUri, MIME_APK)
                addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            host.startActivity(install)
            result.success(null)
        } catch (error: ActivityNotFoundException) {
            result.error("no_installer", "系统没有可用的安装器", null)
        } catch (error: IllegalArgumentException) {
            result.error("invalid_apk", "安装包路径无效", null)
        } catch (error: SecurityException) {
            result.error("install_denied", "系统拒绝启动安装器", null)
        } catch (error: Exception) {
            result.error("install_failed", "无法启动安装器", null)
        }
    }

    private fun validateApk(host: Context, apk: File, expectedVersion: String): String? {
        val updatesDirectory = File(host.cacheDir, "updates").canonicalFile
        if (apk.canonicalFile.parentFile != updatesDirectory) return "安装包路径无效"
        if (!apk.isFile) return "安装包文件不存在"
        val candidate = packageInfoForArchive(host.packageManager, apk) ?: return "安装包无法读取"
        if (candidate.packageName != host.packageName) return "安装包不属于 Nyx"
        if (candidate.versionName != expectedVersion) return "安装包版本与发布信息不符"
        if (candidate.splitNames?.isNotEmpty() == true) return "应用内更新需要完整 APK"
        val installed = packageInfo(host, packageInfoFlags()) ?: return "无法读取当前安装包"
        if (versionCode(candidate) <= versionCode(installed)) return "安装包版本不高于当前版本"
        if (!hasCompatibleSignature(installed, candidate)) return "安装包签名与当前应用不一致"
        return try {
            if (hasCompatibleAbi(apk)) null else "安装包不支持当前设备架构"
        } catch (error: Exception) {
            "安装包内容无法验证"
        }
    }

    private fun hasCompatibleAbi(apk: File): Boolean {
        ZipFile(apk).use { zip ->
            val supportedAbis = Build.SUPPORTED_ABIS
            val packagedAbis = zip.entries().asSequence()
                .mapNotNull { entry ->
                    val parts = entry.name.split('/')
                    if (parts.size == 3 && parts[0] == "lib" &&
                        (parts[2] == "libapp.so" || parts[2] == "libflutter.so")
                    ) parts[1] else null
                }
                .toSet()
            return packagedAbis
                .filter { it in supportedAbis }
                .any { abi ->
                    zip.getEntry("lib/$abi/libflutter.so") != null &&
                        zip.getEntry("lib/$abi/libapp.so") != null
                }
        }
    }

    private fun hasCompatibleSignature(installed: PackageInfo, candidate: PackageInfo): Boolean {
        val installedSigners = currentSigners(installed)
        val candidateSigners = currentSigners(candidate)
        if (installedSigners.isEmpty() || candidateSigners.isEmpty()) return false
        if (installedSigners == candidateSigners) return true
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.P || installedSigners.size != 1) {
            return false
        }
        val history = candidate.signingInfo?.signingCertificateHistory ?: return false
        return installedSigners.single() in history
    }

    @Suppress("DEPRECATION")
    private fun currentSigners(info: PackageInfo): Set<Signature> {
        val signers = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            info.signingInfo?.apkContentsSigners ?: return emptySet()
        } else {
            (info.signatures ?: return emptySet())
        }
        return signers.toSet()
    }

    @Suppress("DEPRECATION")
    private fun packageInfoForArchive(manager: PackageManager, apk: File): PackageInfo? {
        val flags = packageInfoFlags()
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            manager.getPackageArchiveInfo(
                apk.absolutePath,
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            manager.getPackageArchiveInfo(apk.absolutePath, flags)
        }
    }

    @Suppress("DEPRECATION")
    private fun packageInfo(host: Context, flags: Int): PackageInfo? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            host.packageManager.getPackageInfo(
                host.packageName,
                PackageManager.PackageInfoFlags.of(flags.toLong()),
            )
        } else {
            host.packageManager.getPackageInfo(host.packageName, flags)
        }
    }

    @Suppress("DEPRECATION")
    private fun packageInfoFlags(): Int =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) {
            PackageManager.GET_SIGNING_CERTIFICATES
        } else {
            PackageManager.GET_SIGNATURES
        }

    @Suppress("DEPRECATION")
    private fun versionCode(info: PackageInfo): Long =
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.P) info.longVersionCode
        else info.versionCode.toLong()

    private companion object {
        const val CHANNEL = "app.nyx/app_update"
        const val METHOD_INSTALLED_VERSION = "getInstalledVersion"
        const val METHOD_VALIDATE = "validateApk"
        const val METHOD_INSTALL = "installApk"
        const val MIME_APK = "application/vnd.android.package-archive"
    }
}
