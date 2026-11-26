// 定义插件安装与扩展静态诊断共同使用的压缩包资源上限。
final class PluginPackageLimits {
  const PluginPackageLimits({
    this.archiveBytes = 16 * 1024 * 1024,
    this.totalBytes = 16 * 1024 * 1024,
    this.fileBytes = 4 * 1024 * 1024,
    this.jsBytes = 2 * 1024 * 1024,
    this.cssBytes = 512 * 1024,
    this.fileCount = 256,
  });
  final int archiveBytes;
  final int totalBytes;
  final int fileBytes;
  final int jsBytes;
  final int cssBytes;
  final int fileCount;
}
