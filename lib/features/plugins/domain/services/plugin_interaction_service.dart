// 插件与卡片脚本共用的有界交互契约；展示由页面注入，业务宿主不构造 UI。
enum PluginPopupKind { text, confirm, input, display }

final class PluginPopupRequest {
  PluginPopupRequest({
    required this.kind,
    required this.message,
    this.title = '',
    this.defaultValue = '',
    this.confirmLabel = '确定',
    this.cancelLabel = '取消',
    this.multiline = false,
    Iterable<String> customButtons = const [],
  }) : customButtons = List.unmodifiable(customButtons) {
    if (message.length > 32768 ||
        title.length > 240 ||
        defaultValue.length > 32768 ||
        confirmLabel.isEmpty ||
        confirmLabel.length > 80 ||
        cancelLabel.isEmpty ||
        cancelLabel.length > 80 ||
        this.customButtons.length > 5 ||
        this.customButtons.any((item) => item.isEmpty || item.length > 80)) {
      throw ArgumentError('交互内容超出范围');
    }
  }

  factory PluginPopupRequest.fromJson(Map<String, Object?> value) =>
      PluginPopupRequest(
        kind: PluginPopupKind.values.byName(value['kind'] as String),
        message: value['message'] as String,
        title: value['title'] as String? ?? '',
        defaultValue: value['defaultValue'] as String? ?? '',
        confirmLabel: value['confirmLabel'] as String? ?? '确定',
        cancelLabel: value['cancelLabel'] as String? ?? '取消',
        multiline: value['multiline'] as bool? ?? false,
        customButtons: (value['customButtons'] as List? ?? const []).cast<String>(),
      );

  final PluginPopupKind kind;
  final String message;
  final String title;
  final String defaultValue;
  final String confirmLabel;
  final String cancelLabel;
  final bool multiline;
  final List<String> customButtons;
}

/// code 为 1（确认）、0（否定）、null（关闭），自定义按钮为 1001 至 1005。
final class PluginPopupResult {
  const PluginPopupResult({required this.code, this.value});

  final int? code;
  final String? value;
  Map<String, Object?> toJson() => {'code': code, 'value': value};
}

enum PluginNoticeKind { info, success, warning, error }

final class PluginNoticeRequest {
  PluginNoticeRequest({
    required this.message,
    this.title = '',
    this.kind = PluginNoticeKind.info,
    this.duration = const Duration(seconds: 3),
    this.id,
  }) {
    if (message.isEmpty ||
        message.length > 8192 ||
        title.length > 240 ||
        duration < const Duration(milliseconds: 500) ||
        duration > const Duration(seconds: 30) ||
        (id != null && (id!.isEmpty || id!.length > 128))) {
      throw ArgumentError('通知内容超出范围');
    }
  }

  factory PluginNoticeRequest.fromJson(Map<String, Object?> value) =>
      PluginNoticeRequest(
        message: value['message'] as String,
        title: value['title'] as String? ?? '',
        kind: PluginNoticeKind.values.byName(value['kind'] as String? ?? 'info'),
        duration: Duration(milliseconds: value['durationMs'] as int? ?? 3000),
        id: value['id'] as String?,
      );

  final String message;
  final String title;
  final PluginNoticeKind kind;
  final Duration duration;
  final String? id;
}

/// owner 由可信宿主提供；取消必须关闭该请求的界面，不能操作其他调用的通知。
abstract interface class PluginInteractionService {
  Future<PluginPopupResult> popup(
    PluginPopupRequest request, {
    required Object owner,
    required bool Function() isCurrent,
    required Future<void> cancelled,
  });

  Future<String> notify(
    PluginNoticeRequest request, {
    required Object owner,
    required bool Function() isCurrent,
    required Future<void> cancelled,
  });

  Future<void> clearNotices({required Object owner, String? id});
}

/// 有限租约失效与任务取消使用同一失败，用户关闭对话框则返回真实关闭结果。
final class PluginInteractionCancelled implements Exception {
  const PluginInteractionCancelled();
}
