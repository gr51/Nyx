// 声明 Android 文档保存的 Pigeon 强类型契约，供后续生成与双侧适配使用。

import 'dart:typed_data';

import 'package:pigeon/pigeon.dart';

// 本文件只是生成输入，当前运行时仍使用 app.nyx/local_documents。
// 前置条件：先在根 pubspec.yaml 的 dev_dependencies 中加入兼容的 pigeon，
// 并更新锁文件；本切片不安装依赖、不生成文件，也不切换现有调用方。
// 在仓库根目录执行以下命令，必须用同一 Pigeon 版本同时生成 Dart 和 Kotlin：
// dart run pigeon --input pigeons/local_documents.dart
// 仅配置 Android Kotlin 和共享 Dart 输出，不生成其他平台实现。
@ConfigurePigeon(
  PigeonOptions(
    dartOut: 'lib/core/platform/generated/local_documents.g.dart',
    dartPackageName: 'nyx',
    kotlinOut: 'android/app/src/main/kotlin/app/nyx/nyx/documents/LocalDocumentsApi.g.kt',
    kotlinOptions: KotlinOptions(package: 'app.nyx.nyx.documents'),
  ),
)
/// 用户确认并完成写入，或主动取消；失败不能伪装成取消。
enum LocalDocumentSaveOutcome { saved, cancelled }

/// 小型导出内容，不包含目标路径、URI、备份缓存路径或任意文件读取能力。
///
/// Dart 适配层和 Android 实现均须保留现有名称/MIME/扩展名校验，
/// bytes 必须非空且不超过 8 MiB；不可因类型化而移除原有边界校验。
/// 备份继续使用现有流式文件入口，不经本契约复制大文件到内存。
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

/// 只覆盖现有 saveDocument；文件选择仍由 file_selector 处理。
///
/// 接线要求：
/// - Android 插件绑定引擎时注册生成的 setUp，解绑时注销；
/// - 新旧通道必须委托同一保存实现，并与备份共用 pending 占用保护；
/// - 保留 Activity 解绑、工作线程结束和单次完成回调的现有生命周期语义；
/// - Dart 的 saveLocalDocument 保持公共接口与校验不变，仅替换底层调用；
/// - 双侧适配完成且验证通过前，不移除旧 MethodChannel 入口。
@HostApi()
abstract class NyxLocalDocumentsHostApi {
  /// 异步等待系统选择器返回及后台写入完成，不能在启动选择器时报告 saved。
  ///
  /// 用户取消返回 cancelled；无 Activity/选择器、已有任务、写入失败分别
  /// 经 Pigeon 的错误信封报告 unavailable、busy、failed 错误码。
  /// Android 错误不得携带私有路径或原始异常详情。Dart 适配层须继续将
  /// 取消错误 cancelled/canceled 归一为取消，将 channel-error 与缺失插件
  /// 归一为 unavailable，其他未知失败归一为 failed，禁止静默重试保存。
  @async
  LocalDocumentSaveOutcome saveDocument(LocalDocumentSaveRequest request);
}
