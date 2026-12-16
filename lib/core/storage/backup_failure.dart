// 定义界面可安全展示的全量备份失败分类，不携带路径、正文或底层异常。
enum BackupFailureKind {
  notBackup,
  corrupted,
  versionTooNew,
  limitExceeded,
  storage,
  unavailable,
  busy,
}

final class BackupFailure implements Exception {
  const BackupFailure(this.kind);

  final BackupFailureKind kind;

  @override
  String toString() => 'BackupFailure(${kind.name})';
}
