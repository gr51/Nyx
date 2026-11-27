// 定义 Stage 1 SillyTavern 兼容运行时包清单、JSR 描述符、扩展条目与生命周期状态模型。
bool _listEquals<T>(List<T> a, List<T> b) {
  if (a.length != b.length) return false;
  for (var i = 0; i < a.length; i++) {
    if (a[i] != b[i]) return false;
  }
  return true;
}

bool _setEquals<T>(Set<T> a, Set<T> b) =>
    a.length == b.length && a.containsAll(b);

/// Stage 1 兼容运行时的生命周期状态。
enum StCompatLifecycleState {
  uninstalled,
  ready,
  loading,
  running,
  paused,
  backgrounded,
  processRecreated,
  failed,
}

/// 可选下载挂载的 SillyTavern + JSR 兼容运行时包清单。
final class StCompatBundleManifest {
  StCompatBundleManifest({
    required this.stVersion,
    required this.jsrVersion,
    required this.bundleDigestSha256,
    required this.installedAt,
    required this.entryHtmlPath,
    Iterable<String> requiredResources = const [],
    required this.verified,
  }) : requiredResources = List<String>.unmodifiable(requiredResources);

  final String stVersion;
  final String jsrVersion;
  final String bundleDigestSha256;
  final DateTime installedAt;
  final String entryHtmlPath;
  final List<String> requiredResources;
  final bool verified;

  static final RegExp _sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');

  /// 校验 SHA-256 摘要格式是否有效。
  bool get hasValidDigest => _sha256Pattern.hasMatch(bundleDigestSha256);

  /// 运行包已校验、具备合法摘要且声明了入口 HTML 才允许挂载。
  bool get isUsable =>
      verified && hasValidDigest && entryHtmlPath.trim().isNotEmpty;

  StCompatBundleManifest copyWith({
    String? stVersion,
    String? jsrVersion,
    String? bundleDigestSha256,
    DateTime? installedAt,
    String? entryHtmlPath,
    Iterable<String>? requiredResources,
    bool? verified,
  }) {
    return StCompatBundleManifest(
      stVersion: stVersion ?? this.stVersion,
      jsrVersion: jsrVersion ?? this.jsrVersion,
      bundleDigestSha256: bundleDigestSha256 ?? this.bundleDigestSha256,
      installedAt: installedAt ?? this.installedAt,
      entryHtmlPath: entryHtmlPath ?? this.entryHtmlPath,
      requiredResources: requiredResources ?? this.requiredResources,
      verified: verified ?? this.verified,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StCompatBundleManifest &&
        other.stVersion == stVersion &&
        other.jsrVersion == jsrVersion &&
        other.bundleDigestSha256 == bundleDigestSha256 &&
        other.installedAt == installedAt &&
        other.entryHtmlPath == entryHtmlPath &&
        other.verified == verified &&
        _listEquals(other.requiredResources, requiredResources);
  }

  @override
  int get hashCode => Object.hash(
    stVersion,
    jsrVersion,
    bundleDigestSha256,
    installedAt,
    entryHtmlPath,
    verified,
    Object.hashAll(requiredResources),
  );
}

/// JSR（JS-Slash-Runner）兼容桥接包描述符。
final class JsrBundleDescriptor {
  JsrBundleDescriptor({
    required this.version,
    required this.entryScriptPath,
    Iterable<String> stylePaths = const [],
    Iterable<String> capabilities = const [],
    this.digestSha256,
    this.verified = false,
  }) : stylePaths = List<String>.unmodifiable(stylePaths),
       capabilities = Set<String>.unmodifiable(capabilities);

  final String version;
  final String entryScriptPath;
  final List<String> stylePaths;
  final Set<String> capabilities;
  final String? digestSha256;
  final bool verified;

  bool get isReady =>
      verified && version.trim().isNotEmpty && entryScriptPath.trim().isNotEmpty;

  JsrBundleDescriptor copyWith({
    String? version,
    String? entryScriptPath,
    Iterable<String>? stylePaths,
    Iterable<String>? capabilities,
    String? digestSha256,
    bool? verified,
  }) {
    return JsrBundleDescriptor(
      version: version ?? this.version,
      entryScriptPath: entryScriptPath ?? this.entryScriptPath,
      stylePaths: stylePaths ?? this.stylePaths,
      capabilities: capabilities ?? this.capabilities,
      digestSha256: digestSha256 ?? this.digestSha256,
      verified: verified ?? this.verified,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is JsrBundleDescriptor &&
        other.version == version &&
        other.entryScriptPath == entryScriptPath &&
        other.digestSha256 == digestSha256 &&
        other.verified == verified &&
        _listEquals(other.stylePaths, stylePaths) &&
        _setEquals(other.capabilities, capabilities);
  }

  @override
  int get hashCode => Object.hash(
    version,
    entryScriptPath,
    digestSha256,
    verified,
    Object.hashAll(stylePaths),
    Object.hashAllUnordered(capabilities),
  );
}

/// 单个 SillyTavern 前端扩展清单条目。
final class StExtensionEntry {
  StExtensionEntry({
    required this.id,
    required this.displayName,
    required this.version,
    this.scriptPath,
    this.stylePath,
    this.manifestVersion = 1,
    Iterable<String> dependencies = const [],
    this.requiresJsr = false,
    this.enabled = true,
  }) : dependencies = List<String>.unmodifiable(dependencies);

  final String id;
  final String displayName;
  final String version;
  final String? scriptPath;
  final String? stylePath;
  final int manifestVersion;
  final List<String> dependencies;
  final bool requiresJsr;
  final bool enabled;

  StExtensionEntry copyWith({
    String? id,
    String? displayName,
    String? version,
    String? scriptPath,
    String? stylePath,
    int? manifestVersion,
    Iterable<String>? dependencies,
    bool? requiresJsr,
    bool? enabled,
  }) {
    return StExtensionEntry(
      id: id ?? this.id,
      displayName: displayName ?? this.displayName,
      version: version ?? this.version,
      scriptPath: scriptPath ?? this.scriptPath,
      stylePath: stylePath ?? this.stylePath,
      manifestVersion: manifestVersion ?? this.manifestVersion,
      dependencies: dependencies ?? this.dependencies,
      requiresJsr: requiresJsr ?? this.requiresJsr,
      enabled: enabled ?? this.enabled,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StExtensionEntry &&
        other.id == id &&
        other.displayName == displayName &&
        other.version == version &&
        other.scriptPath == scriptPath &&
        other.stylePath == stylePath &&
        other.manifestVersion == manifestVersion &&
        other.requiresJsr == requiresJsr &&
        other.enabled == enabled &&
        _listEquals(other.dependencies, dependencies);
  }

  @override
  int get hashCode => Object.hash(
    id,
    displayName,
    version,
    scriptPath,
    stylePath,
    manifestVersion,
    requiresJsr,
    enabled,
    Object.hashAll(dependencies),
  );
}

/// 兼容运行时在生命周期暂停或进程重建前保存的轻量状态快照。
final class StCompatRuntimeSnapshot {
  StCompatRuntimeSnapshot({
    required this.sessionId,
    required this.lifecycleState,
    required this.activeRoute,
    Iterable<String> enabledExtensionIds = const [],
    required this.capturedAt,
    this.revision = 0,
  }) : enabledExtensionIds = List<String>.unmodifiable(enabledExtensionIds);

  final String sessionId;
  final StCompatLifecycleState lifecycleState;
  final String activeRoute;
  final List<String> enabledExtensionIds;
  final DateTime capturedAt;
  final int revision;

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is StCompatRuntimeSnapshot &&
        other.sessionId == sessionId &&
        other.lifecycleState == lifecycleState &&
        other.activeRoute == activeRoute &&
        other.capturedAt == capturedAt &&
        other.revision == revision &&
        _listEquals(other.enabledExtensionIds, enabledExtensionIds);
  }

  @override
  int get hashCode => Object.hash(
    sessionId,
    lifecycleState,
    activeRoute,
    capturedAt,
    revision,
    Object.hashAll(enabledExtensionIds),
  );
}
