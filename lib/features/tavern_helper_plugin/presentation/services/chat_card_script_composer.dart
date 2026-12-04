// 将兼容脚本的输入框读写交回当前会话草稿 owner；校验原生租约与草稿修订，不发送或生成。
part of 'chat_card_script_host.dart';

extension ChatCardScriptComposer on ChatCardScriptHost {
  Map<String, Object?> _readComposer(bool Function() current) {
    _check(current);
    final session = _session!;
    return {'text': chat.draft, 'draftRevision': session.draftRevision};
  }

  Map<String, Object?> _fillComposer(
    Map<String, Object?> params,
    bool Function() current,
  ) {
    ChatCardScriptHost._keys(params, const {'text', 'expectedDraftRevision'});
    final text = params['text'];
    final expected = params['expectedDraftRevision'];
    if (text is! String ||
        text.length > 65536 ||
        utf8.encode(text).length > 65536 ||
        expected is! int ||
        expected < 0) {
      throw StateError('invalid');
    }
    _check(current);
    final session = _session!;
    if (session.draftRevision != expected) throw StateError('stale');
    if (_writing) throw StateError('busy');
    chat.setDraft(text);
    _check(current);
    if (chat.draft != text) throw StateError('unavailable');
    return _readComposer(current);
  }
}
