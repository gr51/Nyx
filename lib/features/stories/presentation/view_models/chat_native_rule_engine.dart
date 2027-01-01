part of 'chat_view_model.dart';

extension ChatNativeRuleEngine on ChatViewModel {
  void _publishNativeRuleNotices(ChatSession session, List<String> notices) {
    if (!identical(currentSession, session) || notices.isEmpty) return;
    _nativeRuleNoticeSessionId = session.id;
    _nativeRuleNotices.value = List.unmodifiable(notices);
  }

  Future<void> _evaluateNativeRuleEvent(
    ChatSession session,
    RuleTriggerEvent event, {
    String messageText = '',
    int swipeIndex = 0,
    String? messageId,
    String? eventId,
    Map<String, Object?> eventPayload = const {},
  }) async {
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        !identical(currentSession, session) ||
        (_rules == null && _nativeCardRules == null)) {
      return;
    }
    final token = captureSettings();
    if (token == null || token.sessionId != session.id) return;
    final startingRevision = session.revision;
    try {
      final stored = await _rules?.loadPack(session.id);
      if (_disposed ||
          !identical(currentSession, session) ||
          !isSettingsCurrent(token)) {
        return;
      }
      final pack = stored?.pack ?? await _nativeCardRules?.call(session);
      if (pack == null ||
          _disposed ||
          !identical(currentSession, session) ||
          !isSettingsCurrent(token)) {
        return;
      }
      ChatPluginGrant? cardGrant;
      if (stored == null) {
        final digest = sha256
            .convert(utf8.encode(jsonEncode(RulePackCodec.toJson(pack))))
            .toString();
        cardGrant = ChatPluginGrant(
          id: 'nyx-card-rules',
          digest: digest,
          capabilities: const {'card.rules'},
        );
        if (!isPluginGrantActive(token, cardGrant)) return;
      }
      if (session.revision != startingRevision) return;
      final outcome = ChatRuleEvaluation.applyEvent(
        pack: pack,
        session: session,
        event: event,
        messageText: messageText,
        swipeIndex: swipeIndex,
        messageId: messageId,
        eventId: eventId,
        eventPayload: eventPayload,
        isAuthorized: cardGrant == null
            ? null
            : () =>
                  !_disposed &&
                  isSettingsCurrent(token) &&
                  isPluginGrantActive(token, cardGrant!),
      );
      if (outcome.notices.isNotEmpty) {
        _publishNativeRuleNotices(session, outcome.notices);
      }
      if (outcome.stateChanged) {
        _changed(session);
        unawaited(_trackWrite(_persistence.save(session)));
        _notify();
      }
      if (outcome.generationRequests.isNotEmpty) {
        await _runPostEventRuleGenerations(
            session,
            outcome.generationRequests,
            prefix: 'rule-gen:${event.name}:${session.revision}',
            isAuthorized: () =>
                !_disposed &&
                identical(currentSession, session) &&
                isSettingsCurrent(token) &&
                (cardGrant == null || isPluginGrantActive(token, cardGrant)),
          );
      }
    } catch (_) {
      // 规则事件是辅助状态，不阻断编辑、删除、切换候选或变量写入。
    }
  }

  bool _cancelRuleGeneration() {
    final job = _ruleGeneration;
    if (job == null) return false;
    _ruleGeneration = null;
    job.cancel();
    return true;
  }

  static String _buildRuleGenerationPrompt(RuleGenerationRequest request) {
    final base = request.prompt.trim();
    return switch (request.output) {
      RuleGenerationOutput.text => base,
      RuleGenerationOutput.jsonObject =>
        '$base\n\n请仅输出严格合法的 JSON 对象，不要附加解释或代码块标记。',
      RuleGenerationOutput.jsonSchema =>
        '$base\n\n请仅输出严格符合以下 JSON Schema 的 JSON 对象，不要附加解释或代码块标记：\n'
            '${jsonEncode(request.jsonSchema)}',
    };
  }

  static String? _validateRuleGenerationOutput(
    RuleGenerationRequest request,
    String rawText,
  ) {
    final trimmed = rawText.trim();
    if (trimmed.isEmpty) return null;
    if (request.output == RuleGenerationOutput.text) return trimmed;
    var candidate = trimmed;
    if (candidate.startsWith('```')) {
      final firstNewline = candidate.indexOf('\n');
      final lastFence = candidate.lastIndexOf('```');
      if (firstNewline > 0 && lastFence > firstNewline) {
        candidate = candidate.substring(firstNewline + 1, lastFence).trim();
      }
    }
    try {
      final decoded = decodeStrictJsonText(candidate, maxDepth: 16);
      if (decoded is! Map<String, Object?>) return null;
      return jsonEncode(decoded);
    } catch (_) {
      return null;
    }
  }

  /// 串行执行最多 3 个规则辅助生成请求，复用 ChatAuxiliaryGeneration 与用量账本。
  Future<({List<({RuleGenerationRequest request, String text})> results, List<String> notices})>
  _executeRuleGenerationRequests(
    ChatSession session,
    List<RuleGenerationRequest> requests, {
    required int expectedRevision,
    required bool Function() isCurrent,
    required bool flushDirty,
  }) async {
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        requests.isEmpty ||
        _ruleGeneration != null ||
        !isCurrent()) {
      return (
        results: const <({RuleGenerationRequest request, String text})>[],
        notices: const <String>[],
      );
    }
    final results = <({RuleGenerationRequest request, String text})>[];
    final notices = <String>[];
    final capped = requests.take(RuleEngine.maxGenerationRequestsPerEvaluation);
    for (final request in capped) {
      if (_disposed || !isCurrent() || session.revision != expectedRevision) {
        break;
      }
      final prompt = _buildRuleGenerationPrompt(request);
      final raw = request.mode == RuleGenerationMode.raw
          ? ChatAuxiliaryGeneration.freezeRawMessages([
              ChatMessage(role: ChatMessageRole.user, content: prompt),
            ])
          : null;
      late final ChatAuxiliaryGeneration job;
      bool current() =>
          !_disposed &&
          identical(_ruleGeneration, job) &&
          identical(currentSession, session) &&
          session.revision == expectedRevision &&
          isCurrent();
      job = ChatAuxiliaryGeneration(
        revision: expectedRevision,
        repository: _runner.repository,
        isAuthorized: current,
        flush: () async => flushDirty && session.dirty
            ? await _saveStable(session)
            : !session.saveFailed,
        prepare: () => _generation._prepareAuxiliaryGeneration(
          session,
          revision: expectedRevision,
          input: raw == null ? prompt : '',
          raw: raw,
          isCurrent: current,
        ),
        rawMessages: raw,
      );
      _ruleGeneration = job;
      try {
        final rawOutput = await job.settle(Future<String>.microtask(job.run));
        if (!current()) break;
        final validated = _validateRuleGenerationOutput(request, rawOutput);
        if (validated == null) {
          notices.add(
            request.output == RuleGenerationOutput.text
                ? '规则「${request.ruleId}」辅助生成结果为空，已跳过'
                : '规则「${request.ruleId}」生成结果非有效 JSON，已跳过',
          );
          continue;
        }
        results.add((request: request, text: validated));
      } on ChatFailure catch (failure) {
        if (failure.kind == ChatFailureKind.interrupted) break;
        notices.add('规则「${request.ruleId}」辅助生成失败，已跳过');
      } catch (_) {
        notices.add('规则「${request.ruleId}」辅助生成失败，已跳过');
      } finally {
        if (identical(_ruleGeneration, job)) {
          _ruleGeneration = null;
        }
      }
    }
    return (
      results: List<({RuleGenerationRequest request, String text})>.unmodifiable(
        results,
      ),
      notices: List<String>.unmodifiable(notices),
    );
  }

  /// 在回复完成或显式事件后串行执行规则生成请求，并按修订号 CAS 写入消息流，不二次触发规则。
  Future<bool> _runPostEventRuleGenerations(
    ChatSession session,
    List<RuleGenerationRequest> requests, {
    required String prefix,
    required bool Function() isAuthorized,
  }) async {
    if (_disposed ||
        _writesFrozen ||
        _retiredAfterRestore ||
        requests.isEmpty ||
        _ruleGeneration != null ||
        !identical(currentSession, session) ||
        !isAuthorized()) {
      return false;
    }
    final expectedRevision = session.revision;
    final outcome = await _executeRuleGenerationRequests(
      session,
      requests,
      expectedRevision: expectedRevision,
      flushDirty: true,
      isCurrent: () =>
          !_disposed &&
          identical(currentSession, session) &&
          session.revision == expectedRevision &&
          isAuthorized(),
    );
    if (_disposed || !identical(currentSession, session)) return false;
    if (outcome.notices.isNotEmpty) {
      _publishNativeRuleNotices(session, [
        if (_nativeRuleNoticeSessionId == session.id) ..._nativeRuleNotices.value,
        ...outcome.notices,
      ]);
    }
    if (outcome.results.isEmpty ||
        session.revision != expectedRevision ||
        !isAuthorized()) {
      return false;
    }
    final stream = session.messageStream;
    final existingIds = {for (final item in stream.messages) item.id};
    final now = DateTime.now().toUtc();
    final appended = <ChatMessageRecord>[];
    for (final (index, item) in outcome.results.indexed) {
      final id = '$prefix:$index';
      if (existingIds.contains(id)) continue;
      final isSystem = item.request.output != RuleGenerationOutput.text;
      final role = isSystem
          ? ChatMessageRole.system
          : ChatMessageRole.assistant;
      final name = isSystem ? 'System' : session.character.name;
      appended.add(
        ChatMessageRecord(
          id: id,
          role: role,
          name: name,
          hidden: false,
          mes: item.text,
          createdAt: now,
          swipes: [item.text],
          candidateIds: ['candidate-$id-0'],
          swipeId: 0,
          variables: const [{}],
          extra: {'ruleId': item.request.ruleId, 'ruleGeneration': true},
          swipeInfo: const [{}],
        ),
      );
    }
    if (appended.isEmpty) return outcome.results.length == requests.length;
    await _saveNativeStream(
      session.id,
      stream.copyWith(messages: [...stream.messages, ...appended]),
      isCurrent: () =>
          !_disposed &&
          identical(currentSession, session) &&
          session.revision == expectedRevision &&
          isAuthorized(),
    );
    return outcome.results.length == requests.length;
  }
}
