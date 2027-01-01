// 定义仅由聊天宿主签发的一次性角色卡生成租约与按操作取消句柄。
part of 'chat_view_model.dart';

/// In-memory authority for one approved request. Never serialize to a card,
/// plugin grant, RPC payload or session snapshot.
final class ChatCardGenerationAuthorization {
  ChatCardGenerationAuthorization._({
    required this._owner,
    required this._session,
    required this._token,
    required this._revision,
    required DateTime deadline,
    required this._isSourceCurrent,
    required Future<void> sourceRevoked,
    required this._input,
    required this._rawMessages,
    required this._injectedPrompts,
  }) : _deadline = deadline,
       _lifetime = deadline.difference(DateTime.now()) {
    _timer = Timer(_lifetime - _age.elapsed, revoke);
    // 清理时断开回调，避免尚未结束的来源持有聊天宿主或请求正文。
    void Function()? notify = revoke;
    _detachSource = () => notify = null;
    unawaited(
      sourceRevoked.then<void>(
        (_) => notify?.call(),
        onError: (Object _) {
          notify?.call();
        },
      ),
    );
  }

  final ChatViewModel _owner;
  final ChatSession _session;
  final ChatSessionSettingsToken _token;
  final int _revision;
  final DateTime _deadline;
  final Duration _lifetime;
  final Stopwatch _age = Stopwatch()..start();
  final bool Function() _isSourceCurrent;
  final String _input;
  final List<ChatMessage>? _rawMessages;
  final List<ChatPromptInjection> _injectedPrompts;
  Timer? _timer;
  void Function()? _detachSource;
  void Function()? _onRevoked;
  bool _claimed = false;
  bool _revoked = false;

  bool get _isCurrent {
    if (_revoked ||
        _age.elapsed >= _lifetime ||
        !DateTime.now().isBefore(_deadline) ||
        !_owner.isSettingsCurrent(_token) ||
        !identical(_owner.currentSession, _session) ||
        _session.revision != _revision) {
      return false;
    }
    try {
      return _isSourceCurrent();
    } catch (_) {
      return false;
    }
  }

  void _watch(void Function() onRevoked) {
    _onRevoked = onRevoked;
  }

  void _unwatch() {
    _timer?.cancel();
    _timer = null;
    _onRevoked = null;
    _detachSource?.call();
    _detachSource = null;
  }

  /// Revoke this approval, including any operation started with it.
  void revoke() {
    if (_revoked) return;
    _revoked = true;
    final onRevoked = _onRevoked;
    _unwatch();
    onRevoked?.call();
  }
}

final class ChatCardGenerationOperation {
  const ChatCardGenerationOperation._(this.result, this.cancel);

  final Future<String> result;
  final void Function() cancel;
}
