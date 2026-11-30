// 定义纯 Dart 本地文档端口、选择结果与失败类型，隔离文件选择器和原生通道。
import 'dart:typed_data';

typedef PickLocalDocument = Future<Uint8List?> Function({
  required List<String> extensions,
  required int maxBytes,
});

/// 用户选中文档的名称与受限读取后的内容，不包含平台 URI 或访问授权。
typedef LocalFile = ({String name, Uint8List bytes});

typedef PickLocalFile = Future<LocalFile?> Function({
  required List<String> extensions,
  required int maxBytes,
});

final class LocalDocumentTooLarge implements Exception {
  const LocalDocumentTooLarge();
}

enum LocalDocumentIssue { unavailable, busy, failed }

final class LocalDocumentException implements Exception {
  const LocalDocumentException(this.issue, {this.interrupted = false});
  final LocalDocumentIssue issue;
  final bool interrupted;
}

enum LocalDocumentSaveResult { saved, cancelled }

enum LocalDocumentSaveIssue { unavailable, busy, failed }

/// 核对最近选择的导出目标，只移除已确认的不完整副本，并使用新文件名重试。
enum LocalDocumentRecovery { reviewDestination }

final class LocalDocumentSaveException implements Exception {
  const LocalDocumentSaveException(
    this.issue, {
    this.recovery,
    this.interrupted = false,
  });
  final LocalDocumentSaveIssue issue;
  final LocalDocumentRecovery? recovery;
  final bool interrupted;
  @override
  String toString() => 'LocalDocumentSaveException(${issue.name}, recovery: ${recovery?.name})';
}

typedef SaveLocalDocument = Future<LocalDocumentSaveResult> Function({
  required String suggestedName,
  required String mimeType,
  required Uint8List bytes,
});

const maxLocalDocumentSaveBytes = 8 * 1024 * 1024;
const maxLocalPrivateJsonBytes = 64 * 1024 * 1024;

/// 可选的私有缓存文件导出能力，不要求既有文档端口实现新增方法。
/// 仅接受 ZIP/.zip 与 JSON/.json，JSON 上限为 [maxLocalPrivateJsonBytes]。
/// 成功、取消或失败均在文件流关闭后完成，调用方随后可清理暂存源。
abstract interface class LocalPrivateDocumentPort {
  Future<LocalDocumentSaveResult> savePrivateDocument({
    required String sourcePath,
    required String suggestedName,
    required String mimeType,
  });
}

enum BackupDocumentIssue { unavailable, busy, failed, tooLarge }

final class BackupDocumentException implements Exception {
  const BackupDocumentException(
    this.issue, {
    this.recovery,
    this.interrupted = false,
  });
  final BackupDocumentIssue issue;
  final LocalDocumentRecovery? recovery;
  final bool interrupted;
  @override
  String toString() =>
      'BackupDocumentException(${issue.name}, recovery: ${recovery?.name})';
}

/// 已有备份仓储的窄契约；路径仅指应用私有 staging 文件，不是系统文档 URI。
abstract interface class BackupDocumentsPlatform {
  Future<LocalDocumentSaveResult> save({
    required String sourcePath,
    required String suggestedName,
  });
  Future<bool> pick({required String destinationPath});
}

/// 系统文档交互统一入口；取消与失败分离，备份内容不经过整包字节通道。
abstract interface class LocalDocumentPort {
  Future<LocalFile?> pickFile({
    required List<String> extensions,
    required int maxBytes,
  });

  Future<LocalDocumentSaveResult> saveDocument({
    required String suggestedName,
    required String mimeType,
    required Uint8List bytes,
  });

  Future<LocalDocumentSaveResult> saveBackup({
    required String sourcePath,
    required String suggestedName,
  });

  Future<bool> pickBackup({required String destinationPath});
}
