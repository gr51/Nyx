// 定义插件私有二进制文件仓储、不可变读取结果与有界文件契约。
import 'dart:typed_data';

abstract final class PluginFileLimits {
  /// 为元数据和固定头部预留空间，使整份磁盘文件严格小于 16 MiB。
  static const maxBytes = 16 * 1024 * 1024 - 8192 - 12 - 1;
  static const maxPathLength = 1024;
  static const maxMimeTypeLength = 255;
}

enum PluginFileIssue {
  invalidPath,
  invalidMetadata,
  limit,
  corrupt,
  conflict,
  stale,
  unavailable,
}

final class PluginFileException implements Exception {
  const PluginFileException(this.issue);

  final PluginFileIssue issue;
}

final class PluginFileMetadata {
  const PluginFileMetadata({
    required this.path,
    required this.mimeType,
    required this.byteLength,
  });

  /// 插件私有逻辑文件名，原样保留；不是磁盘路径或可跨插件访问的 URL。
  final String path;
  final String mimeType;
  final int byteLength;
}

final class PluginFileData {
  PluginFileData({required this.metadata, required Uint8List bytes})
    : bytes = Uint8List.fromList(bytes).asUnmodifiableView();

  final PluginFileMetadata metadata;
  final Uint8List bytes;
}

/// 文件按插件 ID 隔离，跨会话及插件版本保留。宿主应提供已授权的插件 ID。
///
/// 逻辑文件名区分大小写且不做裁剪或规范化，允许 Unicode、空格及标点；
/// 允许安全的相对 `/` 分段路径，拒绝空名、绝对路径、空段、NUL、反斜杠、
/// 盘符路径及单独的 `.` / `..` 分段。
/// 文件名只作为元数据和同名替换的键，不直接参与磁盘路径拼接。
abstract interface class PluginFileRepository {
  /// 同一插件中的同名文件整份替换；输入字节在排队前复制。
  ///
  /// [isCurrent] 在最终原子发布请求发出前复核，失效时抛出 stale。
  /// 已发出的文件系统操作不因随后撤权而取消。
  Future<PluginFileMetadata> write({
    required String pluginId,
    required String path,
    required Uint8List bytes,
    String mimeType = 'application/octet-stream',
    required bool Function() isCurrent,
  });

  /// 读取原始二进制内容及其文件名、MIME 元数据，不存在时返回 null。
  /// [path] 与写入时的逻辑文件名完全一致，不解析 URL 或其他目录路径。
  Future<PluginFileData?> read({required String pluginId, required String path});

  /// 删除实际存在的文件返回 true，不存在返回 false；不跟随文件链接。
  /// [isCurrent] 在发出删除请求前复核，失效时抛出 stale。
  Future<bool> delete({
    required String pluginId,
    required String path,
    required bool Function() isCurrent,
  });
}
