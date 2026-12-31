// 定义卡片沙箱表面的公共状态、回调契约、帧门控与平台载荷规范化辅助。
import 'dart:async';

import 'background_scripts.dart';
import 'sandbox_failure.dart';
import 'sandbox_projection.dart';
import 'sandbox_script_lease.dart';

enum SandboxSurfaceState { detached, loading, ready, failed, disposed }

/// 已经绑定当前投影文档的请求；业务宿主仍须检查用户授权与保存租约。
typedef SandboxScriptRequest = Future<Object?> Function(
  SandboxFrame frame,
  String documentId,
  String method,
  Map<String, Object?> params,
  bool Function() isCurrent,
);

/// 可观察撤销的宿主回调；同时提供两个回调时只调用此回调。
typedef SandboxLeasedScriptRequest = Future<Object?> Function(
  SandboxFrame frame,
  String documentId,
  String method,
  Map<String, Object?> params,
  SandboxScriptLease lease,
);

/// 由真实脚本请求绑定的文档身份。宿主事件只能投递到该身份对应的 live frame。
typedef SandboxScriptEventDocumentIdentity = ({
  String sessionId,
  int epoch,
  int generation,
  String frameId,
  String documentUrl,
  int revision,
  String documentLeaseId,
});

/// 后台请求只携带通用脚本身份；兼容语义由插件宿主解释。
typedef SandboxBackgroundScriptRequest = Future<Object?> Function(
  SandboxBackgroundScript script,
  String method,
  Map<String, Object?> params,
  SandboxScriptLease lease,
);

typedef SandboxStaticClickHandler = FutureOr<String?> Function(
  SandboxFrame frame,
  String source,
  bool Function() isCurrent,
);

typedef SandboxScriptDocumentRef = ({String url, String leaseId});

final class SandboxScriptFrameGate {
  SandboxScriptDocumentRef? document;
  SandboxScriptDocumentRef? retired;
  bool blocked = false;
  bool changing = false;

  bool admits(SandboxScriptDocumentRef candidate) =>
      !blocked &&
      (document == null || document == candidate) &&
      retired?.url != candidate.url &&
      retired?.leaseId != candidate.leaseId;
}

class SandboxDocumentStatus {
  const SandboxDocumentStatus({
    required this.messageId,
    this.issues = const [],
    this.height,
    this.interactiveScroll = false,
  });
  final String messageId;
  final List<SandboxDocumentIssue> issues;
  final double? height;
  final bool interactiveScroll;
}

class SandboxFrameMeasurement {
  const SandboxFrameMeasurement({
    required this.height,
    required this.viewportHeight,
  });
  final double height;
  final double viewportHeight;
}

enum SandboxBackgroundScriptStatus { ready, failed, timeout }

/// 保留旧探针返回类型；真实会话面不再构造或公开合成镜像。
class SandboxFakeMirror {
  const SandboxFakeMirror({
    required this.mode,
    required this.counter,
    required this.messageCount,
  });
  final String mode;
  final int counter;
  final int messageCount;
}

Map<String, Object?> normalizeSandboxPlatformMap(Map<Object?, Object?> raw) {
  final result = <String, Object?>{};
  for (final entry in raw.entries) {
    final key = entry.key;
    if (key is! String) {
      throw const FormatException('Non-string platform map key');
    }
    result[key] = _normalizePlatformValue(entry.value);
  }
  return Map<String, Object?>.unmodifiable(result);
}

Object? _normalizePlatformValue(Object? value) {
  if (value is Map) {
    return normalizeSandboxPlatformMap(value);
  }
  if (value is List) {
    return List<Object?>.unmodifiable([
      for (final item in value) _normalizePlatformValue(item),
    ]);
  }
  return value;
}

final _frameOriginPattern = RegExp(
  r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}\.invalid$',
);

bool isValidSandboxFrameUrl(String id, String value) {
  if (value.length > 512) return false;
  final uri = Uri.tryParse(value);
  if (uri == null ||
      !uri.isScheme('https') ||
      uri.userInfo.isNotEmpty ||
      uri.hasPort ||
      uri.hasQuery ||
      uri.hasFragment ||
      !_frameOriginPattern.hasMatch(uri.host)) {
    return false;
  }
  final parts = uri.pathSegments;
  return parts.length == 3 &&
      parts[0] == 'frame' &&
      parts[1] == id &&
      (int.tryParse(parts[2]) ?? 0) > 0;
}

SandboxIssue sandboxIssueForHostCode(String code) => switch (code) {
  'busy' => SandboxIssue.busy,
  'unavailable' => SandboxIssue.unavailable,
  'input_too_large' => SandboxIssue.inputTooLarge,
  'invalid_input' => SandboxIssue.invalidInput,
  'renderer_gone' => SandboxIssue.rendererGone,
  _ => SandboxIssue.failed,
};
