// 管理变量镜像的权威加载、flush 失败冻结和会话租约失效，供应用层装配。
import 'dart:async';

import 'package:flutter/foundation.dart';

import '../../domain/models/chat_session_failure.dart';
import '../../domain/variables/variable_binding.dart';
import '../../domain/variables/variable_document_owner.dart';
import '../../domain/variables/variable_store.dart';

/// Construct one per session activation. The composition root supplies owners
/// via openBinding; pages and generation orchestration are deliberately external.
final class VariableController extends ChangeNotifier {
  VariableController({required this.openBinding, this.runtime});

  final OpenVariableBinding openBinding;
  final RuntimeVariablePort? runtime;
  VariableStore? _store;
  VariableWriteLease? _lease;
  ChatSessionFailureKind? _failure;
  Future<bool>? _flushing;
  int _generation = 0;
  bool _loading = false;
  bool _disposed = false;

  /// Null before load, during reload, after failure/deactivation/disposal.
  VariableStore? get store => _store;
  bool get isLoading => _loading;
  bool get needsReset => _store?.needsReset ?? false;
  ChatSessionFailureKind? get failure => _failure;

  /// Reload is also reset: discard optimistic writes only after flush settles,
  /// reopen owners, and install a fresh mirror/lease. False on busy/disposed,
  /// revoked activation, or a redacted loading failure.
  Future<bool> reload() async {
    if (_disposed || _loading || _flushing != null || (_store?.isFlushing ?? false)) {
      return false;
    }
    _lease?.revoke();
    final lease = VariableWriteLease();
    _lease = lease;
    final generation = ++_generation;
    _store = null;
    _failure = null;
    _loading = true;
    notifyListeners();
    try {
      final binding = await openBinding(lease);
      if (!identical(binding.lease, lease)) {
        binding.lease.revoke();
        throw const ChatSessionFailure(ChatSessionFailureKind.invalidRecord);
      }
      if (!_current(generation, lease)) {
        return false;
      }
      _store = VariableStore(snapshot: binding.snapshot, writer: binding, runtime: runtime);
      return true;
    } on Object catch (error) {
      if (_current(generation, lease)) {
        _failure = error is ChatSessionFailure ? error.kind : ChatSessionFailureKind.load;
        lease.revoke();
      }
      return false;
    } finally {
      if (!_disposed && generation == _generation) {
        _loading = false;
        notifyListeners();
      }
    }
  }

  /// Caller gates generation/navigation on this result. A failed store retains
  /// its pending operations and rejects further persistent writes until reload.
  Future<bool> flush() {
    final running = _flushing;
    if (running != null) {
      return running;
    }
    final store = _store;
    if (_disposed || _loading || store == null || !(_lease?.isActive ?? false)) {
      return Future.value(false);
    }
    final completion = Completer<bool>();
    _flushing = completion.future;
    unawaited(_flush(store, _generation, completion));
    return completion.future;
  }

  Future<void> _flush(VariableStore store, int generation,
      Completer<bool> completion) async {
    final saved = await store.flush();
    final current = !_disposed && generation == _generation;
    if (identical(_flushing, completion.future)) {
      _flushing = null;
    }
    if (current) {
      _failure = saved ? null : ChatSessionFailureKind.save;
    }
    completion.complete(saved && current);
    if (current) {
      notifyListeners();
    }
  }

  /// Revoke synchronously before switching the host session. A queued owner
  /// transaction must check this lease immediately before publication.
  void deactivate() {
    if (_disposed) {
      return;
    }
    _lease?.revoke();
    _generation++;
    // A new activation may load while the old owner finishes. Its late ack
    // must neither advance the new mirror nor clear a newer flush gate.
    _flushing = null;
    _store = null;
    _loading = false;
    _failure = null;
    notifyListeners();
  }

  bool _current(int generation, VariableWriteLease lease) =>
      !_disposed && generation == _generation && lease.isActive;

  @override
  void dispose() {
    _lease?.revoke();
    _generation++;
    _store = null;
    _disposed = true;
    super.dispose();
  }
}
