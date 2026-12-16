// 统一备份导入、导出与平台流式传输的容量上限。
abstract final class BackupLimits {
  static const archiveBytes = 1024 * 1024 * 1024;
  static const totalBytes = 1024 * 1024 * 1024 - 16 * 1024 * 1024;
  // 原生卡脚本与普通角色资源共用备份文件流，执行域允许完整 16 MiB 快照及编码开销。
  static const fileBytes = 23 * 1024 * 1024;
  static const manifestBytes = 8 * 1024 * 1024;
  static const files = 30000;
  static const compressionRatio = 200;
  static const pathCharacters = 512;
  static const pathDepth = 32;
}
