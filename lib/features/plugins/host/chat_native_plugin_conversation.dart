// 公开真实会话快照与原子提交，协调插件租约、独立变量所有者和幂等回执。
part of 'chat_native_plugin_host.dart';

final _conversationStates = Expando<_PluginConversationState>();
final _conversationInflight =
    Expando<Map<String, Future<Map<String, Object?>>>>();

final class _PluginConversationState {
  final receipts = <String, ({String digest, Map<String, Object?>? receipt})>{};
}

extension ChatNativePluginConversation on ChatNativePluginHost {
  void _conversationRequire(NyxPluginAccess access, String permission) {
    _require(access, permission);
    final registration = _registrationFor(access.pluginId);
    if (registration == null ||
        !registration.release.manifest.contributions.permissions.contains(
          permission,
        )) {
      throw const NyxPluginRpcException('permission_denied');
    }
  }

  _PluginConversationState _conversationState(NyxPluginAccess access) {
    final found = _conversationStates[access];
    if (found != null) return found;
    final state = _PluginConversationState();
    _conversationStates[access] = state;
    unawaited(
      access.revoked.then((_) {
        state.receipts.clear();
        _conversationStates[access] = null;
      }),
    );
    return state;
  }

  /// 主类只需把同名 interface 方法转交本扩展，所有校验在每次请求内重做。
  Future<Map<String, Object?>> readPluginConversation(NyxPluginAccess access) {
    _conversationRequire(access, 'chat.read');
    _conversationRequire(access, 'variables.read');
    final session = model.currentSession!;
    final inflight = _conversationInflight[this] ??=
        <String, Future<Map<String, Object?>>>{};
    final key =
        '${access.pluginId}:${session.id}:${session.revision}:${session.draftRevision}:${model.busy}:${model.completedReplySerial}';
    final existing = inflight[key];
    if (existing != null) {
      return existing.then((result) {
        _conversationRequire(access, 'chat.read');
        _conversationRequire(access, 'variables.read');
        return result;
      });
    }
    final future = _sessionVariableWriter.serialize(
      session,
      () async {
        for (var attempt = 0; attempt < 3; attempt++) {
          try {
            return await _conversationSnapshot(access);
          } on StateError catch (error) {
            if ((error.message == 'stale' || error.message == 'conflict') &&
                attempt < 2 &&
                identical(model.currentSession, session) &&
                isCurrent) {
              continue;
            }
            rethrow;
          }
        }
        return _conversationSnapshot(access);
      },
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
      revoked: access.revoked,
    );
    inflight[key] = future;
    void clearInflight() {
      if (identical(inflight[key], future)) inflight.remove(key);
    }

    future.then<void>(
      (_) => clearInflight(),
      onError: (_, _) => clearInflight(),
    );
    return future;
  }

  Future<Map<String, Object?>> _conversationSnapshot(
    NyxPluginAccess access,
  ) async {
    for (var attempt = 0; attempt < 3; attempt++) {
      _conversationRequire(access, 'chat.read');
      _conversationRequire(access, 'variables.read');
      final session = model.currentSession!;
      final revision = session.revision;
      final characterId = session.promptCharacter.id;
      void check() {
        _conversationRequire(access, 'chat.read');
        _conversationRequire(access, 'variables.read');
        if (!identical(model.currentSession, session) ||
            session.revision != revision ||
            session.promptCharacter.id != characterId) {
          throw StateError('stale');
        }
      }

      try {
        final isolatedOwner = conversationScopes;
        Future<Map<String, NyxPluginConversationScopeSnapshot>>
        collect() async {
          final shared = await model.capturePluginConversationScopes(
            checkCurrent: check,
          );
          check();
          final isolated = isolatedOwner == null
              ? <String, NyxPluginConversationScopeSnapshot>{}
              : await isolatedOwner.readConversationScopes(access);
          check();
          if (isolated.length > 64) throw StateError('limit');
          for (final key in isolated.keys) {
            if (!RegExp(
              r'^(?:preset|(?:script|extension):[^\x00-\x1f\x7f]{1,128})$',
            ).hasMatch(key)) {
              throw StateError('invalid');
            }
          }
          return {...shared, ...isolated};
        }

        final first = await collect();
        check();
        final characterData = await _resourceService.readCurrentCharacter(
          access,
        );
        check();
        final stream = session.messageStream;
        final view = session.projectedMessageVariables();
        final target = view == null ? null : stream.messages[view.target];
        final source = view == null ? null : stream.messages[view.source];
        final settings = session.worldbookSettings;
        final effective = settings.effective;
        final completedLink = stream.turnLinks
            .where((link) => link.state.id == model.completedReplyTurnId)
            .firstOrNull;
        final generatingLink = stream.turnLinks
            .where((link) => link.state.status == ChatTurnStatus.generating)
            .lastOrNull;
        return {
          'revision': revision,
          'messageProjection': view == null || target == null || source == null
              ? null
              : {
                  'messageId': target.id,
                  'candidateId': target.candidateIds[target.swipeId],
                  'sourceIndex': view.source,
                  'sourceId': source.id,
                  'sourceCandidateId': source.candidateIds[source.swipeId],
                  'key': view.key,
                  if (view.value != null) 'value': view.value,
                },
          'messages': [
            for (final record in stream.messages)
              // 酒馆在渲染第一楼时会把开场中的宏替换后写回 chat[0].mes，
              // 卡片随后读取到的是已代入人设名的正文；这里给插件提供同一视图。
              _conversationMessage(
                record,
                selectedText: record.isOpening ? session.openingText : null,
              ),
          ],
          'variables': {
            'chat': stream.chatVariables,
            for (final entry in first.entries) entry.key: entry.value.values,
          },
          'scopeRevisions': {
            'chat': revision,
            for (final entry in first.entries) entry.key: entry.value.revision,
          },
          'settings': {
            'worldbook': {
              'overrides': {
                if (settings.scanDepth != null) 'scanDepth': settings.scanDepth,
                if (settings.characterBudget != null)
                  'characterBudget': settings.characterBudget,
                if (settings.includeNames != null)
                  'includeNames': settings.includeNames,
                if (settings.contextPercentage != null)
                  'contextPercentage': settings.contextPercentage,
                if (settings.budgetCap != null) 'budgetCap': settings.budgetCap,
                if (settings.maxRecursionSteps != null)
                  'maxRecursionSteps': settings.maxRecursionSteps,
                if (settings.insertionStrategy != null)
                  'insertionStrategy': settings.insertionStrategy,
                if (settings.useGroupScoring != null)
                  'useGroupScoring': settings.useGroupScoring,
                if (settings.overflowAlert != null)
                  'overflowAlert': settings.overflowAlert,
              },
              'effective': {
                'scanDepth': effective.scanDepth,
                'characterBudget': effective.budget,
                'includeNames': effective.includeNames,
                'minimumActivations': effective.minimumActivations,
                'minimumDepthMax': effective.minimumDepthMax,
                'recursive': effective.recursive,
                'caseSensitive': effective.caseSensitive,
                'matchWholeWords': effective.matchWholeWords,
                'contextPercentage':
                    settings.contextPercentage ??
                    ChatWorldbookSettings.defaultContextPercentage,
                'budgetCap':
                    settings.budgetCap ??
                    ChatWorldbookSettings.defaultBudgetCap,
                'maxRecursionSteps':
                    settings.maxRecursionSteps ??
                    ChatWorldbookSettings.defaultMaxRecursionSteps,
                'insertionStrategy':
                    settings.insertionStrategy ??
                    ChatWorldbookSettings.defaultInsertionStrategy,
                'useGroupScoring': settings.useGroupScoring ?? false,
                'overflowAlert': settings.overflowAlert ?? false,
              },
            },
          },
          'context': {
            'sessionId': session.id,
            'chatId': session.id,
            'characterId': characterId,
            'sessionCharacterId': session.character.id,
            'characterName': session.promptCharacter.name,
            'userName': session.macros.userName,
            'characterData': characterData,
            'characterAvatar': session.promptCharacter.portraitPath == null
                ? null
                : 'character/portrait.png',
            'personaId': session.persona?.id,
            'personaName': session.persona?.name,
            'personaAvatar': session.persona?.avatarId,
            'composer': {
              'text': model.draft,
              'draftRevision': session.draftRevision,
            },
            'generation': {
              'busy': model.busy,
              'completedSerial': model.completedReplySerial,
              'completedMessageId': completedLink?.assistantMessageId,
              'generatingMessageId': generatingLink?.assistantMessageId,
              'completedMessageIndex': completedLink == null
                  ? null
                  : stream.indexOfId(completedLink.assistantMessageId),
              'generatingMessageIndex': generatingLink == null
                  ? null
                  : stream.indexOfId(generatingLink.assistantMessageId),
            },
            'chatHistory': [
              for (final item in model.sessions.where(
                (item) => item.character.id == session.character.id,
              ))
                {
                  'id': item.id,
                  'title': item.customTitle ?? item.id,
                  'characterId': item.character.id,
                  'characterName': item.character.name,
                  'createdAt': item.createdAt.toUtc().toIso8601String(),
                  'updatedAt': item.updatedAt.toUtc().toIso8601String(),
                },
            ],
          },
          'eventCursor': eventBus.latestCursor,
        };
      } on StateError catch (error) {
        final sameSession =
            identical(model.currentSession, session) &&
            session.promptCharacter.id == characterId &&
            session.revision != revision;
        if (error.message == 'stale' && sameSession && attempt < 2) {
          continue;
        }
        rethrow;
      }
    }
    throw StateError('stale');
  }

  Future<Map<String, Object?>> commitPluginConversation(
    NyxPluginAccess access, {
    required int expectedRevision,
    required String operationId,
    required Map<String, Object?> change,
  }) async {
    _conversationRequire(access, 'chat.read');
    _conversationRequire(access, 'variables.read');
    if (operationId.isEmpty ||
        operationId.length > 128 ||
        operationId.contains(RegExp(r'[\x00-\x1f\x7f]')) ||
        expectedRevision < 0 ||
        expectedRevision >= PluginConversationMutation.maxRevision) {
      throw StateError('invalid');
    }
    final frozen = PluginConversationMutation.freeze(change);
    final type = PluginConversationMutation.string(frozen, 'type');
    void check() {
      _conversationRequire(access, 'chat.read');
      _conversationRequire(access, 'variables.read');
      if (type == 'variables.replace') {
        _conversationRequire(access, 'variables.write');
      } else if (const {
        'messages.patch',
        'messages.create',
        'messages.delete',
        'messages.rotate',
        'settings.worldbook',
      }.contains(type)) {
        _conversationRequire(access, 'chat.write');
        final rows = frozen[type == 'messages.create' ? 'messages' : 'patches'];
        if (rows is List &&
            rows.any(
              (row) =>
                  row is Map &&
                  (row.containsKey('data') || row.containsKey('variables')),
            )) {
          _conversationRequire(access, 'variables.write');
        }
      } else {
        throw StateError('invalid');
      }
    }

    check();
    final key = sha256
        .convert(
          utf8.encode(
            jsonEncode([access.pluginId, access.digest, operationId]),
          ),
        )
        .toString();
    final digest = sha256
        .convert(
          utf8.encode(
            jsonEncode([
              expectedRevision,
              PluginConversationMutation.canonical(frozen),
            ]),
          ),
        )
        .toString();
    final state = _conversationState(access);
    final session = model.currentSession!;
    final characterId = session.promptCharacter.id;
    final captured = session.messageStream;
    final String? messageId =
        type == 'variables.replace' && frozen['scope'] == 'message'
        ? PluginConversationMutation.string(frozen, 'messageId')
        : null;
    final record = messageId == null
        ? null
        : captured.messageAt(captured.indexOfId(messageId));
    final int? swipe = record == null
        ? null
        : frozen.containsKey('swipeIndex')
        ? PluginConversationMutation.integer(frozen['swipeIndex'])
        : record.swipeId;
    final candidateId = swipe == null ? null : record!.candidateIdAt(swipe);
    if (messageId != null && candidateId == null) throw StateError('stale');
    var targetRevision = expectedRevision;
    void checkTarget({bool revision = true}) {
      check();
      if (!identical(model.currentSession, session) ||
          session.promptCharacter.id != characterId ||
          revision && session.revision != targetRevision) {
        throw StateError('stale');
      }
      if (messageId != null && revision) {
        final live = session.messageStream.messageAt(
          session.messageStream.indexOfId(messageId),
        );
        if (live?.candidateIdAt(swipe!) != candidateId) {
          throw StateError('stale');
        }
      }
    }

    return _sessionVariableWriter.serialize(
      session,
      () async {
        check();
        final previous = state.receipts[key];
        final durable = model.readPluginConversationReceipt(key);
        if (previous != null && previous.digest != digest ||
            durable != null && durable['digest'] != digest) {
          throw StateError('invalid');
        }
        if (previous?.receipt case final receipt?) return receipt;
        if (previous != null || durable != null) {
          checkTarget(revision: false);
          final snapshot = await _conversationSnapshot(access);
          final receipt = <String, Object?>{
            'revision': snapshot['revision'],
            'snapshot': snapshot,
          };
          state.receipts[key] = (digest: digest, receipt: receipt);
          return receipt;
        }
        checkTarget();
        while (state.receipts.length >= 256) {
          state.receipts.remove(state.receipts.keys.first);
        }
        var committed = false;
        void didCommit({int? sessionRevision}) {
          if (sessionRevision != null) {
            targetRevision = PluginConversationMutation.revision(
              sessionRevision,
            );
          }
          committed = true;
          state.receipts[key] = (digest: digest, receipt: null);
        }

        if (type == 'variables.replace') {
          PluginConversationMutation.validateVariableChange(frozen);
          final scope = PluginConversationMutation.scopeKey(frozen);
          if (scope == 'global' ||
              scope == 'character' &&
                  session.promptCharacter.isLibraryManaged) {
            final expectedScopeRevision = frozen['expectedScopeRevision'];
            if (expectedScopeRevision == null) throw StateError('conflict');
            await model.commitPluginConversationSharedScope(
              scope: scope,
              expectedSessionRevision: expectedRevision,
              expectedScopeRevision: PluginConversationMutation.revision(
                expectedScopeRevision,
              ),
              operationIdentity: key.substring(0, 32),
              values: PluginConversationMutation.object(frozen['values']),
              checkCurrent: checkTarget,
              onCommitted: didCommit,
            );
          } else if (scope == 'preset' ||
              scope.startsWith('script:') ||
              scope.startsWith('extension:')) {
            final owner = conversationScopes;
            if (owner == null) throw StateError('unavailable');
            final expectedScopeRevision = frozen['expectedScopeRevision'];
            if (expectedScopeRevision == null) throw StateError('conflict');
            await owner.commitConversationScope(
              access,
              scope: frozen['scope']! as String,
              scopeId: frozen['scopeId'] as String?,
              expectedRevision: PluginConversationMutation.revision(
                expectedScopeRevision,
              ),
              operationId: operationId,
              requestDigest: digest,
              values: VariableValues(
                PluginConversationMutation.object(frozen['values']),
              ).entries,
              checkCurrent: checkTarget,
              onCommitted: didCommit,
            );
            checkTarget();
          } else {
            await model.commitPluginConversation(
              expectedRevision: expectedRevision,
              change: frozen,
              receiptKey: key,
              requestDigest: digest,
              checkCurrent: checkTarget,
              onCommitted: didCommit,
            );
          }
        } else {
          await model.commitPluginConversation(
            expectedRevision: expectedRevision,
            change: frozen,
            receiptKey: key,
            requestDigest: digest,
            checkCurrent: checkTarget,
            onCommitted: didCommit,
          );
        }
        if (!committed) throw StateError('save_failed');
        checkTarget();
        eventBus.publish('conversation.changed', sessionId, {
          'revision': session.revision,
          'type': type,
        });
        final snapshot = await _conversationSnapshot(access);
        checkTarget();
        final receipt = <String, Object?>{
          'revision': snapshot['revision'],
          'snapshot': snapshot,
        };
        state.receipts[key] = (digest: digest, receipt: receipt);
        return receipt;
      },
      isCurrent: () {
        _check(access);
        return isCurrent;
      },
      revoked: access.revoked,
    );
  }

  Future<Map<String, Object?>> readPluginConversationHistory(
    NyxPluginAccess access,
    String id,
  ) async {
    _conversationRequire(access, 'chat.read');
    _conversationRequire(access, 'variables.read');
    return model.readPluginConversationHistory(id);
  }
}

Map<String, Object?> _conversationMessage(
  ChatMessageRecord record, {
  String? selectedText,
}) => {
  'id': record.id,
  'role': record.role.value,
  'name': record.name,
  'hidden': record.hidden,
  'text': selectedText ?? record.mes,
  'swipes': selectedText == null
      ? record.swipes
      : [
          for (var index = 0; index < record.swipes.length; index++)
            index == record.swipeId ? selectedText : record.swipes[index],
        ],
  'swipeIndex': record.swipeId,
  'variables': record.variables,
  'swipeInfo': record.swipeInfo,
  'candidateIds': record.candidateIds,
  'createdAt': record.createdAt.toUtc().toIso8601String(),
};
