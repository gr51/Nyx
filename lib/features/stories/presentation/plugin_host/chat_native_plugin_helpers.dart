// 宿主隔离编解码助手与内部状态模型。
part of 'chat_native_plugin_host.dart';

/// 在独立 Isolate 中完成 JSON 解码与可选点分路径投影，避免将数 MB 完整文档跨 Isolate 传回主线程。
Object? _decodeAndProjectCharacterDocument(
  Uint8List bytes,
  List<String>? fields,
) {
  final decoded = jsonDecode(utf8.decode(bytes));
  if (fields == null || fields.isEmpty || decoded is! Map) {
    return decoded;
  }
  final projected = <String, Object?>{};
  for (final path in fields) {
    final segments = path.split('.');
    Object? cursor = decoded;
    var found = true;
    for (final segment in segments) {
      if (cursor is Map && cursor.containsKey(segment)) {
        cursor = cursor[segment];
      } else {
        found = false;
        break;
      }
    }
    if (!found) continue;
    var target = projected;
    for (var i = 0; i < segments.length - 1; i++) {
      final segment = segments[i];
      final existing = target[segment];
      if (existing is Map<String, Object?>) {
        target = existing;
      } else {
        final next = <String, Object?>{};
        target[segment] = next;
        target = next;
      }
    }
    target[segments.last] = cursor;
  }
  return projected;
}

/// 在独立 Isolate 中序列化完整角色文档与期望快照，避免闭包捕获宿主实例或阻塞主线程。
Future<(Uint8List, Uint8List)> _encodeCharacterReplacePairAsync(
  Map<String, Object?> content,
  Map<String, Object?> expected,
) => Isolate.run(
  () => (
    Uint8List.fromList(utf8.encode(jsonEncode(content))),
    Uint8List.fromList(utf8.encode(jsonEncode(expected))),
  ),
);

final class _MessageVariableTarget {
  const _MessageVariableTarget(this.record, this.index, this.candidateId);

  final ChatMessageRecord record;
  final int index;
  final String candidateId;
}

final class _ChatNativeCardTextRewriter implements NyxCardTextRewriter {
  _ChatNativeCardTextRewriter(this.rewriter, {required this.isCurrent});

  final NyxCardTextRewriter rewriter;
  final bool Function() isCurrent;

  @override
  Future<List<String>> rewriteTexts(
    List<({String text, String placement, int? depth})> texts, {
    required String stage,
  }) async {
    if (!isCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    final rewritten = await rewriter.rewriteTexts(texts, stage: stage);
    if (!isCurrent()) {
      throw const PluginStateException(PluginStateIssue.stale);
    }
    return rewritten;
  }
}

final class _ChatNativeCardRuntimeAttachment {
  _ChatNativeCardRuntimeAttachment(
    this.runtime,
    this.registrationToken,
    this.request, {
    this.requestIsCurrent,
  });

  final NyxCardRuntime runtime;
  final Object? registrationToken;
  final ({String cardId, String protocol, String? requires}) request;
  final bool Function()? requestIsCurrent;
  final result = Completer<String?>();
  bool attached = false;
}

final class _ChatNativeGenerationLease {
  _ChatNativeGenerationLease({
    required this.token,
    required this.revision,
    required this.current,
    required this.release,
  });

  final ChatSessionSettingsToken token;
  final int revision;
  final bool Function() current;
  final VoidCallback release;
  final _cancelled = Completer<void>();
  final _detachSignals = <VoidCallback>[];
  PluginGenerationAuthorization? authorization;
  void Function()? cancelOperation;
  bool started = false;
  bool _disposed = false;

  Future<void> get cancelled => _cancelled.future;
  bool get isCurrent => !_disposed && !_cancelled.isCompleted && current();

  void check() {
    if (!isCurrent) dispose(cancel: true);
  }

  void requireCurrent() {
    if (!isCurrent) {
      throw const PluginGenerationPolicyException(
        PluginGenerationPolicyIssue.stale,
      );
    }
  }

  void observe(Future<void> signal) {
    if (_disposed) return;
    _ChatNativeGenerationLease? target = this;
    _detachSignals.add(() => target = null);
    unawaited(
      signal.then<void>(
        (_) => target?.dispose(cancel: true),
        onError: (Object _) => target?.dispose(cancel: true),
      ),
    );
  }

  void dispose({bool cancel = false}) {
    if (_disposed) return;
    _disposed = true;
    for (final detach in _detachSignals) {
      detach();
    }
    _detachSignals.clear();
    authorization?.close();
    if (!_cancelled.isCompleted) _cancelled.complete();
    if (cancel) cancelOperation?.call();
    release();
  }
}
