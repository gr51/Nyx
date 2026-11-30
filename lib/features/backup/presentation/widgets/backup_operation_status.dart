// 仅在手动备份操作或失败恢复时展示反馈，不占用正常空闲状态的页面空间。
import 'package:material_ui/material_ui.dart';

import '../../domain/backup_failure.dart';
import '../view_models/backup_view_model.dart';

String backupFailureLabel(BackupFailureKind kind) => switch (kind) {
  BackupFailureKind.notBackup => '这不是 Nyx 备份，请选择备份 ZIP。',
  BackupFailureKind.corrupted => '备份不完整或已损坏，请重新选择文件。',
  BackupFailureKind.versionTooNew => '备份来自较新版本，请更新 Nyx 后再恢复。',
  BackupFailureKind.limitExceeded => '备份超过可处理的大小或数量限制，请缩小备份范围。',
  BackupFailureKind.storage => '无法完成文件操作，请检查可用空间后重试。',
  BackupFailureKind.unavailable => '当前无法访问文件，请返回后重试。',
  BackupFailureKind.busy => '请等待当前操作完成。',
};

class BackupOperationStatus extends StatelessWidget {
  const BackupOperationStatus({super.key, required this.model});

  final BackupViewModel model;

  @override
  Widget build(BuildContext context) {
    if (model.busy) {
      final label = switch (model.phase) {
        BackupPhase.measuring => '正在读取备份范围…',
        BackupPhase.exporting => '正在导出备份…',
        BackupPhase.picking => '请选择备份文件',
        BackupPhase.previewing => '正在检查备份…',
        BackupPhase.restoring => '正在恢复，请勿关闭应用…',
        BackupPhase.idle => '正在处理…',
      };
      return Padding(
        padding: const EdgeInsets.only(top: 20),
        child: Semantics(
          liveRegion: true,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(label),
              const SizedBox(height: 12),
              const LinearProgressIndicator(),
            ],
          ),
        ),
      );
    }
    final String text;
    final VoidCallback? retry;
    if (model.rollbackPending) {
      if (model.canRetryRecovery) {
        text = model.commitDirectionUnknown
            ? '尚未确认恢复结果。请重试，其他操作保持暂停。'
            : model.commitCleanupPending
            ? '数据已恢复，收尾未完成。请重试，其他操作保持暂停。'
            : '备份恢复未能撤销。请重试撤销，完成前其他操作保持暂停。';
        retry = model.retryRollback;
      } else {
        text = model.commitDirectionUnknown
            ? '恢复已中断，尚未确认恢复结果。写入已暂停。'
            : model.commitCleanupPending
            ? '数据已恢复，但恢复进程已中断，无法完成清理。写入已暂停。'
            : '恢复进程已中断，无法确认数据已撤销。写入已暂停。';
        retry = null;
      }
    } else if (model.rebuildFailed) {
      text = '数据已恢复，但尚未重新载入。请重试，完成前其他操作保持暂停。';
      retry = model.retryRebuild;
    } else if (model.resumeFailed) {
      text = '未能恢复应用操作，请重试。';
      retry = model.retryResume;
    } else if (model.failure case final failure?) {
      text = backupFailureLabel(failure.kind);
      retry = null;
    } else {
      return const SizedBox.shrink();
    }
    return Padding(
      padding: const EdgeInsets.only(top: 20),
      child: Semantics(
        liveRegion: true,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              text,
              style: TextStyle(color: Theme.of(context).colorScheme.error),
            ),
            if (retry != null) ...[
              const SizedBox(height: 8),
              TextButton(
                key: const Key('backup-recover'),
                onPressed: retry,
                child: const Text('重试'),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
