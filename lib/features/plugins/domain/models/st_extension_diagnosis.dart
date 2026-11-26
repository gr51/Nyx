// 定义 ST 扩展的静态兼容摘要，始终禁止直接运行且不持有源码或网络地址。
enum StExtensionKind { page, service, data, unknown }

enum StExtensionCapability {
  dom,
  jquery,
  network,
  nodeEndpoint,
  stContext,
  events,
  generation,
  promptInjection,
  slashCommands,
  settings,
  worldInfo,
  chatAccess,
  macros,
  templates,
  tokenizers,
  dynamicCode,
}

enum StExtensionBlocker {
  unsupportedStHost,
  pageHostRequired,
  networkUnavailable,
  nodeBackendRequired,
  dependenciesUnresolved,
  clientVersionUnverified,
  dynamicCodeNotInspected,
}

final class StExtensionManifestSummary {
  StExtensionManifestSummary({
    required this.displayName,
    required Iterable<String> requiredModules,
    required Iterable<String> optionalModules,
    required Iterable<String> extensionDependencies,
    required this.minimumClientVersion,
    required this.hasScript,
    required this.hasStyle,
    required this.hasHooks,
    required this.hasGenerationInterceptor,
    required this.unknownFieldCount,
  }) : requiredModules = List.unmodifiable(requiredModules),
       optionalModules = List.unmodifiable(optionalModules),
       extensionDependencies = List.unmodifiable(extensionDependencies);

  final String displayName;
  final List<String> requiredModules;
  final List<String> optionalModules;
  final List<String> extensionDependencies;

  /// ST 的声明版本，不能与 Nyx 应用版本比较；未声明时为 null。
  final String? minimumClientVersion;
  final bool hasScript;
  final bool hasStyle;
  final bool hasHooks;
  final bool hasGenerationInterceptor;
  final int unknownFieldCount;

  @override
  String toString() => 'StExtensionManifestSummary(<redacted>)';
}

final class StExtensionDiagnosis {
  StExtensionDiagnosis({
    required this.manifest,
    required this.kind,
    required Iterable<StExtensionCapability> capabilities,
    required Iterable<StExtensionBlocker> blockers,
    required this.fileCount,
    required this.uncompressedBytes,
    required this.scannedFileCount,
    required this.scannedBytes,
  }) : capabilities = Set.unmodifiable(capabilities),
       blockers = Set.unmodifiable(blockers);

  final StExtensionManifestSummary manifest;

  /// 启发式主类型：页面能力优先，其次服务、数据；无证据时为 unknown。
  final StExtensionKind kind;
  final Set<StExtensionCapability> capabilities;
  final Set<StExtensionBlocker> blockers;
  final int fileCount;
  final int uncompressedBytes;
  final int scannedFileCount;
  final int scannedBytes;

  /// 静态摘要不是安全审计，未命中的能力不代表不存在。
  bool get isExhaustive => false;
  bool get canRunDirectly => false;
  bool get canInstallAsNyxPlugin => false;

  @override
  String toString() => 'StExtensionDiagnosis(<redacted>)';
}
