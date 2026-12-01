// 在系统导出选择器启动前记录匿名恢复标记，并向用户提供失败副本的核对操作。
package app.nyx.nyx.documents

import android.app.Activity
import android.app.AlertDialog
import android.content.Context
import android.os.Handler
import android.os.Looper
import java.lang.ref.WeakReference
import java.util.concurrent.Executors

internal enum class DocumentExportStart { READY, BUSY, RECOVERY_REQUIRED, FAILED }

internal class LocalDocumentExportRecovery(context: Context) {
    private val applicationContext = context.applicationContext
    private val preferences by lazy {
        applicationContext.getSharedPreferences("local_document_export_recovery", Context.MODE_PRIVATE)
    }

    // 所有公开入口与共享状态仅在主线程访问，磁盘操作统一交给串行后台队列。
    fun prepare(operationId: String, completed: (DocumentExportStart) -> Unit) {
        if (activeOperation != null) {
            completed(DocumentExportStart.BUSY)
            return
        }
        if (pendingNotice != null) {
            showNotice()
            completed(DocumentExportStart.RECOVERY_REQUIRED)
            return
        }
        activeOperation = operationId
        io.execute {
            var marker: String? = null
            val status = try {
                marker = preferences.getString(PENDING_OPERATION, null)
                if (marker != null) {
                    DocumentExportStart.RECOVERY_REQUIRED
                } else if (preferences.edit().putString(PENDING_OPERATION, operationId).commit()) {
                    marker = operationId
                    DocumentExportStart.READY
                } else {
                    DocumentExportStart.FAILED
                }
            } catch (_: RuntimeException) {
                DocumentExportStart.FAILED
            }
            main.post {
                if (status != DocumentExportStart.READY) {
                    if (activeOperation == operationId) activeOperation = null
                    pendingNotice = marker
                }
                completed(status)
                showNotice()
            }
        }
    }

    fun finish(operationId: String, needsInspection: Boolean, completed: (Boolean) -> Unit) {
        io.execute {
            var marker: String? = operationId
            var inspected = false
            var committed = false
            try {
                marker = preferences.getString(PENDING_OPERATION, null)
                inspected = true
                if (needsInspection) {
                    if (marker != operationId &&
                        preferences.edit().putString(PENDING_OPERATION, operationId).commit()) {
                        marker = operationId
                    }
                    committed = marker == operationId
                } else if (marker == operationId) {
                    if (preferences.edit().remove(PENDING_OPERATION).commit()) {
                        marker = null
                        committed = true
                    }
                } else {
                    committed = marker == null
                }
            } catch (_: RuntimeException) {
                // 保留恢复提示；标记收尾失败须由调用方转为失败回执。
            }
            main.post {
                if (activeOperation == operationId) activeOperation = null
                pendingNotice = marker
                completed(inspected && committed)
                showNotice()
            }
        }
    }

    fun attach(activity: Activity) {
        host = WeakReference(activity)
        io.execute {
            val marker = try {
                preferences.getString(PENDING_OPERATION, null)
            } catch (_: RuntimeException) {
                null
            }
            main.post {
                pendingNotice = marker
                showNotice()
            }
        }
    }

    fun detach(activity: Activity?) {
        if (activity == null || host?.get() !== activity) return
        notice?.dismiss()
        notice = null
        host = null
    }

    private fun showNotice() {
        val marker = pendingNotice ?: return
        if (activeOperation != null || notice != null) return
        val activity = host?.get() ?: return
        if (activity.isFinishing || activity.isDestroyed) return
        try {
            val dialog = AlertDialog.Builder(activity)
                .setTitle("请检查上次导出")
                .setMessage(
                    "上次导出未确认完成。请在系统文件管理器中打开刚才选择的保存位置，" +
                        "核对是否存在空文件或不完整副本。仅在确认属于本次导出后删除该副本，" +
                        "保留原有文件，再返回应用使用新文件名重新导出。"
                )
                .setPositiveButton("知道了") { _, _ ->
                    pendingNotice = null
                    io.execute {
                        try {
                            if (preferences.getString(PENDING_OPERATION, null) == marker) {
                                if (!preferences.edit().remove(PENDING_OPERATION).commit()) {
                                    main.post { pendingNotice = marker }
                                }
                            }
                        } catch (_: RuntimeException) {
                            main.post { pendingNotice = marker }
                        }
                    }
                }
                .create()
            notice = dialog
            dialog.setOnDismissListener { if (notice === dialog) notice = null }
            dialog.show()
        } catch (_: RuntimeException) {
            notice = null
        }
    }

    private companion object {
        const val PENDING_OPERATION = "pending_export_operation"
        val io = Executors.newSingleThreadExecutor()
        val main = Handler(Looper.getMainLooper())
        var activeOperation: String? = null
        var pendingNotice: String? = null
        var host: WeakReference<Activity>? = null
        var notice: AlertDialog? = null
    }
}
