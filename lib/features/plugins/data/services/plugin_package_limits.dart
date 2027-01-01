// 定义可选的插件包读取配额；默认导入不限制字节数或文件数。
final class PluginPackageLimits {
  const PluginPackageLimits({
    this.archiveBytes,
    this.totalBytes,
    this.fileBytes,
    this.jsBytes,
    this.cssBytes,
    this.fileCount,
  });
  final int? archiveBytes;
  final int? totalBytes;
  final int? fileBytes;
  final int? jsBytes;
  final int? cssBytes;
  final int? fileCount;
}
