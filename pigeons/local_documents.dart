// 声明 Android 文档导入、导出与取消失败结果的 Pigeon 标准通道契约。

import 'package:pigeon/pigeon.dart';

// 在允许依赖解析与代码生成后，从仓库根目录同时生成 Dart 和 Kotlin：
// dart run pigeon --input pigeons/local_documents.dart
// 每个 BinaryMessenger 注册一个文档宿主，Dart 与 Kotlin 都使用默认空后缀。
// 双端适配接通前继续使用 app.nyx/local_documents。
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/core/platform/generated/local_documents.g.dart',
    dartPackageName: 'nyx',
    kotlinOut:
        'android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentsApi.g.kt',
    kotlinOptions: KotlinOptions(
      package: 'app.nyx.nyx.documents',
      errorClassName: 'LocalDocumentsPigeonError',
      useJni: false,
    ),
  ),
)
/// 兼容已有小型保存契约；新入口使用 LocalDocumentTransferResult。
enum LocalDocumentSaveOutcome { saved, cancelled }

/// 只有用户关闭系统选择器才返回 cancelled；生命周期中断属于 failed。
enum LocalDocumentTransferOutcome { completed, cancelled, failed }

enum LocalDocumentFailureCode {
  unavailable,
  busy,
  invalidInput,
  tooLarge,
  failed,
}

/// 核对上次选择的导出目标，清理已确认的不完整副本后以新名称重试。
enum LocalDocumentRecoveryAction { reviewDestination }

/// 由可信 Dart 调用者创建；同一引擎绑定内 operationId 不得复用。
/// sessionId/epoch/generation 必须全空（应用级）或全非空（会话级）。
/// Android 将此身份绑定到本次选择器及后台任务；Dart 发布结果前核对整组身份
/// 和当前会话，丢弃迟到结果。文件权限仍由系统选择器授予。
class LocalDocumentRequestScope {
  LocalDocumentRequestScope({
    required this.operationId,
    this.sessionId,
    this.epoch,
    this.generation,
  });

  String operationId;
  String? sessionId;
  int? epoch;
  int? generation;
}

/// 固定枚举替代原始异常、路径、URI 和提供方错误文本。
class LocalDocumentFailure {
  LocalDocumentFailure({
    required this.code,
    required this.interrupted,
    this.recovery,
  });

  LocalDocumentFailureCode code;
  bool interrupted;
  LocalDocumentRecoveryAction? recovery;
}

/// 小型导出内容；不包含目标 URI，也不提供任意文件读取能力。
/// 两端保留名称/MIME/扩展名校验，bytes 非空且不超过 8 MiB。
class LocalDocumentSaveRequest {
  LocalDocumentSaveRequest({
    required this.suggestedName,
    required this.mimeType,
    required this.bytes,
  });

  String suggestedName;
  String mimeType;
  Uint8List bytes;
}

/// Dart 先将受支持的扩展名映射为 MIME 白名单，Android 再独立校验。
/// maxBytes 为空时不设产品字节配额；指定时必须为正数，逐块核对实际读取量。
/// 整包字节通道仍受平台 ByteArray 容量约束，不按提供方 SIZE 分配内存。
class LocalDocumentPickRequest {
  LocalDocumentPickRequest({required this.mimeTypes, this.maxBytes});

  List<String> mimeTypes;
  int? maxBytes;
}

/// 只返回显示名称与有界正文；不返回系统 URI、授权令牌或私有缓存路径。
class LocalDocumentPickedFile {
  LocalDocumentPickedFile({required this.name, required this.bytes});

  String name;
  Uint8List bytes;
}

/// 只接受应用私有 staging 内经过规范路径校验的现有普通文件。
/// 仅 ZIP/.zip（最多 1 GiB）和 JSON/.json（最多 64 MiB）；不整包过通道。
/// sourcePath 仅在可信 Dart/Android 适配器间使用，不暴露给 JS 或事件日志。
class LocalDocumentPrivateExportRequest {
  LocalDocumentPrivateExportRequest({
    required this.sourcePath,
    required this.suggestedName,
    required this.mimeType,
  });

  String sourcePath;
  String suggestedName;
  String mimeType;
}

/// destinationPath 必须是应用私有 staging 内预留的安全目标。
/// 使用有界后台流写入，最多 1 GiB；失败清理本次部分文件，不覆盖既有文件。
class LocalDocumentBackupImportRequest {
  LocalDocumentBackupImportRequest({required this.destinationPath});

  String destinationPath;
}

/// scope 必须原样回显；failed 当且仅当 failure 非空。
/// 只有 pickDocument 的 completed 结果携带 file；取消与失败均不携带 file。
/// 其他 completed 表示流关闭且发布完成，调用方随后才可清理暂存源。
class LocalDocumentTransferResult {
  LocalDocumentTransferResult({
    required this.scope,
    required this.outcome,
    this.file,
    this.failure,
  });

  LocalDocumentRequestScope scope;
  LocalDocumentTransferOutcome outcome;
  LocalDocumentPickedFile? file;
  LocalDocumentFailure? failure;
}

/// 新旧通道共用同一 Android 插件的排他占用和恢复记录。
/// 平台线程管理 Activity、待处理请求和结果回调；流读写、大字节复制、
/// 规范路径检查及恢复标记 I/O 交后台执行，发布前再核对此次操作。
/// 引擎解绑时注销 API，撤销在途操作并完成流关闭及清理；回调最多完成一次。
/// 缺少通道映射为 unavailable；未知错误映射为 failed，不自动重复导入或导出。
@HostApi()
abstract class NyxLocalDocumentsHostApi {
  /// 保留既有 schema 签名供迁移；Kotlin 传 unavailable/busy/failed，
  /// 需核对目标时 details 为 {"recovery": "review_destination"}。
  /// channel-error 映射 unavailable，未知通道错误映射 failed，不自动重试。
  @asyncCallback
  LocalDocumentSaveOutcome saveDocument(LocalDocumentSaveRequest request);

  /// 将 completed.file 映射 LocalFile；cancelled 映射 null，failed 抛类型化失败。
  @asyncCallback
  LocalDocumentTransferResult pickDocument(
    LocalDocumentRequestScope scope,
    LocalDocumentPickRequest request,
  );

  /// 小字节保存；只在用户确认且写入收尾后返回 completed。
  @asyncCallback
  LocalDocumentTransferResult exportDocument(
    LocalDocumentRequestScope scope,
    LocalDocumentSaveRequest request,
  );

  /// 供 savePrivateDocument/saveBackup 共用；保留残留目标恢复标记与截断防护。
  @asyncCallback
  LocalDocumentTransferResult exportPrivateDocument(
    LocalDocumentRequestScope scope,
    LocalDocumentPrivateExportRequest request,
  );

  /// 只写可信应用预留的 staging，不把任意目标路径交给脚本。
  @asyncCallback
  LocalDocumentTransferResult importBackup(
    LocalDocumentRequestScope scope,
    LocalDocumentBackupImportRequest request,
  );
}
