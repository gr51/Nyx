// 将兼容采样字段映射为当前会话的稀疏覆盖，经原有会话租约与修订 CAS 持久化。
part of 'chat_card_script_host.dart';

const _compatibilitySamplingFields = <String, ChatSamplingField>{
  'temp_openai': ChatSamplingField.temperature,
  'top_p_openai': ChatSamplingField.topP,
  'freq_pen_openai': ChatSamplingField.frequencyPenalty,
  'pres_pen_openai': ChatSamplingField.presencePenalty,
  'openai_max_tokens': ChatSamplingField.maxTokens,
};

extension ChatCardScriptSessionSettings on ChatCardScriptHost {
  /// 只投影会话显式覆盖；缺失键继承现有配置，null 明确省略该请求参数。
  Map<String, Object?> get _chatCompletionSettings {
    final fields = _session!.samplingOverrides.fields;
    return {
      for (final entry in _compatibilitySamplingFields.entries)
        if (fields.containsKey(entry.value)) entry.key: fields[entry.value],
    };
  }

  Future<Object?> _writeSessionSampling(
    Map<String, Object?> input,
    String documentId,
    bool Function() isCurrent,
    Future<void> revoked,
  ) {
    final params = ChatCardScriptHost._safe(input);
    if (params.keys.any(
      (key) => !const {
        'op',
        'settings',
        'reset',
        'expectedRevision',
        'opId',
      }.contains(key),
    )) {
      throw StateError('unsupported');
    }
    final expected = params['expectedRevision'];
    final opId = params['opId'];
    final reset = params['reset'];
    if (params['op'] != 'sessionSettings.set' ||
        expected is! int ||
        expected < 0 ||
        expected > 9007199254740991 ||
        opId is! String ||
        opId.isEmpty ||
        opId.length > 128 ||
        reset is! List ||
        reset.any((key) => key is! String)) {
      throw StateError('invalid');
    }
    final patch = ChatCardScriptHost._map(params['settings']);
    if (patch.keys.any(
          (key) => !_compatibilitySamplingFields.containsKey(key),
        ) ||
        reset.any((key) => !_compatibilitySamplingFields.containsKey(key))) {
      throw StateError('unsupported');
    }
    if (reset.toSet().length != reset.length || reset.any(patch.containsKey)) {
      throw StateError('invalid');
    }
    final digest = sha256
        .convert(utf8.encode(jsonEncode(ChatCardScriptHost._canonical(params))))
        .toString();
    final key = (documentId, opId);
    final session = _session!;
    return _serializeWrite<Object?>(
      session,
      (current) async {
        _check(current);
        final receipt = _receipts[key];
        if (receipt != null) {
          if (receipt.digest != digest) throw StateError('conflict');
          return {'revision': receipt.revision};
        }
        if (_receipts.length >= 256) throw StateError('limit');
        if (session.revision != expected) throw StateError('stale');
        final fields = Map<ChatSamplingField, Object?>.of(
          session.samplingOverrides.fields,
        );
        for (final field in reset) {
          fields.remove(_compatibilitySamplingFields[field]);
        }
        for (final entry in patch.entries) {
          final field = _compatibilitySamplingFields[entry.key]!;
          final value = entry.value;
          if (value != null &&
              (field.isInteger ? value is! int : value is! num)) {
            throw StateError('invalid');
          }
          fields[field] = value;
        }
        final next = ChatSamplingOverrides(fields);
        if (!next.valid) throw StateError('invalid');
        final revision = await chat.commitCardSamplingOverrides(
          _token!,
          next,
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
