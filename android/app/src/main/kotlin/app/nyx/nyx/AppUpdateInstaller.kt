// 应用内更新安装通道：把 Flutter 下载到私有目录的 APK 通过 FileProvider 交给系统安装器。
package app.nyx.nyx

import android.content.ActivityNotFoundException
import android.content.Intent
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

class AppUpdateInstaller : FlutterPlugin, ActivityAware, MethodChannel.MethodCallHandler {
    private var channel: MethodChannel? = null
    private var activity: android.app.Activity? = null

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
        activity = null
    }

    override fun onDetachedFromActivity() {
        activity = null
    }

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        if (call.method != METHOD_INSTALL) {
            result.notImplemented()
            return
        }
        val path = call.argument<String>("path")?.trim().orEmpty()
        if (path.isEmpty()) {
            result.error("bad_args", "安装包路径为空", null)
            return
        }
        val host = activity
        if (host == null) {
            result.error("no_activity", "当前没有可用的界面", null)
            return
        }
        val apk = File(path)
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
        try {
            host.startActivity(install)
            result.success(null)
        } catch (error: ActivityNotFoundException) {
            result.error("no_installer", "系统没有可用的安装器", null)
        }
    }

    private companion object {
        const val CHANNEL = "app.nyx/app_update"
        const val METHOD_INSTALL = "installApk"
        const val MIME_APK = "application/vnd.android.package-archive"
    }
}
