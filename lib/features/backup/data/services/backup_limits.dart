// 统一备份导入、导出与平台流式传输的容量上限。
abstract final class BackupLimits {
  static const archiveBytes = 1024 * 1024 * 1024;
  static const totalBytes = 1024 * 1024 * 1024 - 16 * 1024 * 1024;
  static const fileBytes = 16 * 1024 * 1024;
  static const manifestBytes = 8 * 1024 * 1024;
  static const files = 30000;
  static const compressionRatio = 200;
  static const pathCharacters = 512;
  static const pathDepth = 32;
}
