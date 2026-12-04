// 将酒馆世界书设置补丁写为当前会话覆盖，沿用租约、幂等回执和保存前修订校验。
part of 'chat_card_script_host.dart';

extension ChatCardScriptWorldbookSettings on ChatCardScriptHost {
  Future<Object?> _writeWorldbookSettings(
    Map<String, Object?> input,
    String documentId,
    bool Function() isCurrent,
    Future<void> revoked,
  ) {
    final params = ChatCardScriptHost._safe(input);
    ChatCardScriptHost._keys(params, const {
      'settings',
      'expectedRevision',
      'opId',
    });
    final expected = params['expectedRevision'];
    final opId = params['opId'];
    if (expected is! int ||
        expected < 0 ||
        opId is! String ||
        opId.isEmpty ||
        opId.length > 128) {
      throw StateError('invalid');
    }
    final patch = ChatCardScriptHost._map(params['settings']);
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode(
              ChatCardScriptHost._canonical({
                'method': 'worldbook.settings.set',
                ...params,
              }),
            ),
          ),
        )
        .toString();
    final key = (documentId, opId);
    final session = _session!;
    return _serializeWrite<Object?>(
      session,
      (current) async {
        final receipt = _receipts[key];
        if (receipt != null) {
          if (receipt.digest != digest) throw StateError('conflict');
          return {'revision': receipt.revision};
        }
        if (_receipts.length >= 256) throw StateError('limit');
        if (session.revision != expected) throw StateError('stale');
        final settings = TavernLorebookSettings.apply(
          session.worldbookSettings,
          patch,
        );
        final revision = await chat.commitCardWorldbookSettings(
          _token!,
          settings,
          expectedRevision: expected,
          isCurrent: current,
        );
        _check(current);
        _receipts[key] = (digest: digest, revision: revision);
        return {'revision': revision};
      },
      isCurrent: isCurrent,
      revoked: revoked,
    );
  }
}
