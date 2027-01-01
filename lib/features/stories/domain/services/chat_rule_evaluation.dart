// 冻结规则提示并按规范消息流的选中候选路径保存变量结算与去重状态。
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:nyx/domain/models/prompt_role.dart';
import 'package:nyx/features/rules/domain/models/rule_definition.dart';
import 'package:nyx/features/rules/domain/models/rule_prompt_contribution.dart';
import 'package:nyx/features/rules/domain/services/rule_engine.dart';

import '../models/chat_message.dart';
import '../models/chat_message_record.dart';
import '../models/chat_message_stream.dart';
import '../models/chat_message_stream_writes.dart';
import '../models/chat_message_visibility.dart';
import '../models/chat_session.dart';
import '../models/chat_turn.dart';
import '../models/variable_address.dart';
import '../models/variable_snapshot.dart';
import '../models/variable_values.dart';
import 'chat_prompt_parts.dart';

final class ChatRuleEvaluation {
  ChatRuleEvaluation._(
    this.pack,
    this.before,
    this._overrides,
    this._onceIds,
    this._sources,
    this._tailTurnId,
    this._parentState,
    this._text,
    this._swipeIndex,
    this._isAuthorized,
  );

  static const metadataKey = 'nyx_rule_state_v1';
  static const _engine = RuleEngine();

  final RulePack pack;
  final RuleExecutionResult before;
  final Map<String, Object?> _overrides;
  final Set<String> _onceIds;
  final Map<String, Object?> _sources;
  final String? _tailTurnId;
  final Map<String, Object?> _parentState;
  final String _text;
  final int _swipeIndex;
  final bool Function()? _isAuthorized;

  factory ChatRuleEvaluation.beforeSend({
    bool Function()? isAuthorized,
    required RulePack pack,
    required ChatSession session,
    required VariableSnapshot snapshot,
    required String text,
    int swipeIndex = 0,
    int? totalPromptBudget,
  }) {
    final state = _selectedState(session.messageStream);
    final sources =
        snapshot.values[VariableAddress.chat(session.id)]?.entries ??
        const <String, Object?>{};
    final overrides = _applicableOverrides(state, sources);
    final once = _readOnce(state);
    final storedVersion = _readPackVersion(state);
    final rawContext = <String, Object?>{...sources, ...overrides};
    final frozenPack = pack.frozenCopy();
    final migrated = storedVersion < frozenPack.version
        ? _engine.migrateVariables(
            frozenPack,
            rawContext,
            fromVersion: storedVersion,
          )
        : (variables: rawContext, version: storedVersion);
    final context = migrated.variables;
    final result = _engine.evaluate(
      pack: frozenPack,
      event: RuleTriggerEvent.beforeSend,
      context: RuleExecutionContext(
        variables: context,
        messageText: text,
        swipeIndex: swipeIndex,
        totalPromptBudget: totalPromptBudget,
        emittedOnceIds: once,
      ),
    );
    // 只保存规则改变的键，不能把回复变量投影整体写回基础变量后再次重放。
    return ChatRuleEvaluation._(
      frozenPack,
      result,
      _changes(overrides, rawContext, result.variables),
      {...once, ...result.newlyEmittedOnceIds},
      sources,
      session.turns.lastOrNull?.id,
      _selectedState(
        session.messageStream,
        endBefore: session.turns.length - 1,
      ),
      text,
      swipeIndex,
      isAuthorized,
    );
  }

  /// 对显式生命周期事件（编辑/删除/切换候选/变量变更）求值并把变更写回当前分支。
  static ({
    bool stateChanged,
    List<String> notices,
    List<RuleDiagnostic> diagnostics,
    List<RuleGenerationRequest> generationRequests,
  })
  applyEvent({
    required RulePack pack,
    required ChatSession session,
    required RuleTriggerEvent event,
    String messageText = '',
    int swipeIndex = 0,
    String? messageId,
    String? eventId,
    Map<String, Object?> eventPayload = const {},
    bool Function()? isAuthorized,
  }) {
    if (isAuthorized != null && !isAuthorized()) {
      return (
        stateChanged: false,
        notices: const [],
        diagnostics: const [],
        generationRequests: const [],
      );
    }
    final frozenPack = pack.frozenCopy();
    final hasMatchingRules = frozenPack.rules.any(
      (rule) =>
          rule.enabled &&
          rule.trigger == event &&
          rule.schemaVersion == RuleDefinition.currentSchemaVersion,
    );
    final stream = session.messageStream;
    final state = _selectedState(stream);
    final storedVersion = _readPackVersion(state);
    final needsMigration =
        storedVersion < frozenPack.version && frozenPack.migrations.isNotEmpty;
    if (!hasMatchingRules && !needsMigration) {
      return (
        stateChanged: false,
        notices: const [],
        diagnostics: const [],
        generationRequests: const [],
      );
    }
    final sources = session.projectedChatVariables();
    final overrides = _applicableOverrides(state, sources);
    final once = _readOnce(state);
    final rawContext = <String, Object?>{...sources, ...overrides};
    final migrated = needsMigration
        ? _engine.migrateVariables(
            frozenPack,
            rawContext,
            fromVersion: storedVersion,
          )
        : (variables: rawContext, version: storedVersion);
    final result = _engine.evaluate(
      pack: frozenPack,
      event: event,
      context: RuleExecutionContext(
        variables: migrated.variables,
        messageText: messageText,
        swipeIndex: swipeIndex,
        emittedOnceIds: once,
        messageId: messageId,
        eventId: eventId,
        eventPayload: eventPayload,
      ),
    );
    if (isAuthorized != null && !isAuthorized()) {
      return (
        stateChanged: false,
        notices: const [],
        diagnostics: const [],
        generationRequests: const [],
      );
    }
    final nextVariables = VariableValues(
      _changes(overrides, rawContext, result.variables),
    ).entries;
    final nextOnce = {...once, ...result.newlyEmittedOnceIds}.toList()..sort();
    if (nextOnce.length > 4096) {
      throw const FormatException('规则去重状态超出预算');
    }
    final variablesChanged = !_same(overrides, nextVariables);
    final onceChanged = nextOnce.length != once.length;
    final versionChanged = storedVersion < frozenPack.version;
    final appendedRecords = _buildInsertedRecords(
      session,
      result.insertedMessages,
      prefix: 'rule:${event.name}:${session.revision}',
      existingIds: {for (final item in stream.messages) item.id},
    );
    if (!variablesChanged &&
        !onceChanged &&
        !versionChanged &&
        appendedRecords.isEmpty) {
      return (
        stateChanged: false,
        notices: result.notices,
        diagnostics: result.diagnostics,
        generationRequests: result.generationRequests,
      );
    }
    final anchor = _latestActiveAssistantAnchor(stream);
    final oldState = _asMap(stream.chatMetadata[metadataKey]);
    final nextSources = <String, Object?>{
      for (final key in nextVariables.keys)
        if (sources.containsKey(key)) key: sources[key],
    };
    if (anchor != null) {
      final message = anchor.record;
      final candidateIndex = message.swipeId;
      final branch = <String, Object?>{
        'path': anchor.path,
        'packVersion': frozenPack.version,
        'variables': nextVariables,
        'sources': nextSources,
        'onceIds': nextOnce,
      };
      final updated = ChatMessageRecord(
        id: message.id,
        role: message.role,
        name: message.name,
        hidden: message.hidden,
        mes: message.mes,
        createdAt: message.createdAt,
        swipes: message.swipes,
        candidateIds: message.candidateIds,
        swipeId: message.swipeId,
        variables: message.variables,
        extra: message.extra,
        swipeInfo: [
          for (final (index, info) in message.swipeInfo.indexed)
            if (index == candidateIndex)
              {...info, metadataKey: branch}
            else
              info,
        ],
      );
      session.replaceMessageStream(
        stream.copyWith(
          messages: [
            for (final item in stream.messages)
              if (item.id == updated.id) updated else item,
            ...appendedRecords,
          ],
          chatMetadata: {
            ...stream.chatMetadata,
            metadataKey: {
              ...oldState,
              'packVersion': frozenPack.version,
              'variables': nextVariables,
              'onceIds': nextOnce,
              'branchVersion': 1,
              'legacy': oldState['branchVersion'] == 1
                  ? _asMap(oldState['legacy'])
                  : oldState,
            },
          },
        ),
      );
    } else {
      final rootState = <String, Object?>{
        'packVersion': frozenPack.version,
        'variables': nextVariables,
        'sources': nextSources,
        'onceIds': nextOnce,
      };
      session.replaceMessageStream(
        stream.copyWith(
          messages: [...stream.messages, ...appendedRecords],
          chatMetadata: {
            ...stream.chatMetadata,
            metadataKey: oldState['branchVersion'] == 1
                ? {
                    ...oldState,
                    'packVersion': frozenPack.version,
                    'variables': nextVariables,
                    'onceIds': nextOnce,
                    'legacy': rootState,
                  }
                : {...oldState, ...rootState},
          },
        ),
      );
    }
    return (
      stateChanged: true,
      notices: result.notices,
      diagnostics: result.diagnostics,
      generationRequests: result.generationRequests,
    );
  }

  /// 当前候选路径的只读变量视图；外部变量写入优先于已经失效的规则覆盖。
  static Map<String, Object?> projectedVariables(ChatSession session) {
    final sources = session.projectedChatVariables();
    return Map.unmodifiable({
      ...sources,
      ..._applicableOverrides(_selectedState(session.messageStream), sources),
    });
  }

  /// 导出当前选中候选路径上的规则状态快照（packVersion、规则覆盖变量、onceIds）。
  static ({
    int packVersion,
    Map<String, Object?> variables,
    List<String> onceIds,
  })
  exportRuleState(ChatSession session) {
    final state = _selectedState(session.messageStream);
    final sources = session.projectedChatVariables();
    final overrides = _applicableOverrides(state, sources);
    final once = _readOnce(state).toList()..sort();
    return (
      packVersion: _readPackVersion(state),
      variables: Map.unmodifiable(overrides),
      onceIds: List.unmodifiable(once),
    );
  }

  /// 构造包含导入会话变量与规则分支状态的新消息流，不直接修改 live session。
  static ChatMessageStream applyImportedState(
    ChatMessageStream stream, {
    required Map<String, Object?> chatVariables,
    required Map<String, Object?> ruleVariables,
    required List<String> onceIds,
    required int packVersion,
  }) {
    final normalizedChatVars = VariableValues(chatVariables).entries;
    final normalizedRuleVars = VariableValues(ruleVariables).entries;
    final sortedOnce = onceIds.toSet().toList()..sort();
    if (sortedOnce.length > 4096) {
      throw const FormatException('规则去重状态超出预算');
    }
    final nextSources = <String, Object?>{
      for (final key in normalizedRuleVars.keys)
        if (normalizedChatVars.containsKey(key)) key: normalizedChatVars[key],
    };
    final oldState = _asMap(stream.chatMetadata[metadataKey]);
    final anchor = _latestActiveAssistantAnchor(stream);
    if (anchor != null) {
      final message = anchor.record;
      final candidateIndex = message.swipeId;
      final branch = <String, Object?>{
        'path': anchor.path,
        'packVersion': packVersion,
        'variables': normalizedRuleVars,
        'sources': nextSources,
        'onceIds': sortedOnce,
      };
      final updated = ChatMessageRecord(
        id: message.id,
        role: message.role,
        name: message.name,
        hidden: message.hidden,
        mes: message.mes,
        createdAt: message.createdAt,
        swipes: message.swipes,
        candidateIds: message.candidateIds,
        swipeId: message.swipeId,
        variables: message.variables,
        extra: message.extra,
        swipeInfo: [
          for (final (index, info) in message.swipeInfo.indexed)
            if (index == candidateIndex)
              {...info, metadataKey: branch}
            else
              info,
        ],
      );
      return stream.copyWith(
        messages: [
          for (final item in stream.messages)
            if (item.id == updated.id) updated else item,
        ],
        chatMetadata: {
          ...stream.chatMetadata,
          'variables': normalizedChatVars,
          metadataKey: {
            ...oldState,
            'packVersion': packVersion,
            'variables': normalizedRuleVars,
            'onceIds': sortedOnce,
            'branchVersion': 1,
            'legacy': oldState['branchVersion'] == 1
                ? _asMap(oldState['legacy'])
                : oldState,
          },
        },
      );
    }
    final rootState = <String, Object?>{
      'packVersion': packVersion,
      'variables': normalizedRuleVars,
      'sources': nextSources,
      'onceIds': sortedOnce,
    };
    return stream.copyWith(
      chatMetadata: {
        ...stream.chatMetadata,
        'variables': normalizedChatVars,
        metadataKey: oldState['branchVersion'] == 1
            ? {
                ...oldState,
                'packVersion': packVersion,
                'variables': normalizedRuleVars,
                'onceIds': sortedOnce,
                'legacy': rootState,
              }
            : {...oldState, ...rootState},
      },
    );
  }

  VariableSnapshot promptSnapshot(
    VariableSnapshot original,
    String sessionId,
  ) => VariableSnapshot.fromValues(
    revision: original.revision,
    values: {
      ...original.values,
      VariableAddress.chat(sessionId): VariableValues(before.variables),
    },
  );

  String systemText(RulePromptPosition position) => before.promptContributions
      .where((item) => item.position == position)
      .map((item) => item.content)
      .join('\n');

  /// 复核本次规则求值绑定的逐会话授权是否仍然有效。
  bool get isAuthorized => _isAuthorized?.call() ?? true;

  bool get requiresGrant => _isAuthorized != null;

  List<DepthNote> get depthNotes => [
    for (final item in before.promptContributions)
      if (item.position == RulePromptPosition.atDepth)
        (
          depth: item.depth,
          order: item.order,
          role: PromptRole.system,
          text: item.content,
        ),
  ];

  Map<String, Object?> completionState(String turnId) {
    var overrides = _overrides;
    var once = _onceIds;
    if (_tailTurnId == turnId) {
      final parentOverrides = _applicableOverrides(_parentState, _sources);
      final parentOnce = _readOnce(_parentState);
      final input = {..._sources, ...parentOverrides};
      final result = _engine.evaluate(
        pack: pack,
        event: RuleTriggerEvent.beforeSend,
        context: RuleExecutionContext(
          variables: input,
          messageText: _text,
          swipeIndex: _swipeIndex,
          emittedOnceIds: parentOnce,
        ),
      );
      overrides = _changes(parentOverrides, input, result.variables);
      once = {...parentOnce, ...result.newlyEmittedOnceIds};
    }
    if (once.length > 4096) throw const FormatException('规则去重状态超出预算');
    return {
      'variables': VariableValues(overrides).entries,
      'sources': {
        for (final key in overrides.keys)
          if (_sources.containsKey(key)) key: _sources[key],
      },
      'onceIds': once.toList()..sort(),
    };
  }

  ({List<String> notices, List<RuleGenerationRequest> generationRequests})
  complete(
    ChatSession session,
    ChatTurn turn, {
    Map<String, Object?> eventPayload = const {},
    Map<String, Object?>? preparedState,
  }) => completePrepared(
    session,
    turn,
    pack: pack,
    state: preparedState ?? completionState(turn.id),
    isAuthorized: _isAuthorized,
    beforeNotices: before.notices,
    eventPayload: eventPayload,
  );

  static ({List<String> notices, List<RuleGenerationRequest> generationRequests})
  completePrepared(
    ChatSession session,
    ChatTurn turn, {
    required RulePack pack,
    required Map<String, Object?> state,
    required bool Function()? isAuthorized,
    List<String> beforeNotices = const [],
    Map<String, Object?> eventPayload = const {},
  }) {
    const empty = (
      notices: <String>[],
      generationRequests: <RuleGenerationRequest>[],
    );
    if ((isAuthorized != null && !isAuthorized()) ||
        turn.status != ChatTurnStatus.complete ||
        turn.assistantVisibility == ChatMessageVisibility.deleted) {
      return empty;
    }
    final stream = session.messageStream;
    final turnIndex = session.turns.indexWhere((item) => item.id == turn.id);
    if (turnIndex < 0) return empty;
    final current = session.turns[turnIndex];
    if (current.assistantText != turn.assistantText ||
        current.assistantVisibility == ChatMessageVisibility.deleted ||
        current.status != ChatTurnStatus.complete) {
      return empty;
    }
    final link = stream.turnLinks[turnIndex];
    final message = stream.messageAt(
      stream.indexOfId(link.assistantMessageId),
    )!;
    final candidateId = turn.assistantCandidateIds[turn.selectedReply];
    final candidateIndex = message.swipeId;
    if (message.candidateIds[candidateIndex] != candidateId) return empty;
    final paths = _pathsThrough(stream, turnIndex);
    final existing = _asMap(message.selectedInfo[metadataKey]);
    // 同一候选的完成回调即使换了求值器实例也不能再次结算。
    if (existing['path'] == paths.canonical ||
        existing['path'] == paths.legacy) {
      return empty;
    }
    final path = paths.canonical;

    final acceptedOnce = _readOnce(state);
    final sources = session.projectedChatVariables();
    // 新回复的变量投影优先于发送前的旧覆盖，避免旧钳位遮住本轮更新。
    final overrides = _applicableOverrides(state, sources);
    final context = <String, Object?>{...sources, ...overrides};
    final result = _engine.evaluate(
      pack: pack,
      event: RuleTriggerEvent.afterReply,
      context: RuleExecutionContext(
        variables: context,
        messageText: turn.assistantText,
        swipeIndex: candidateIndex,
        emittedOnceIds: acceptedOnce,
        eventPayload: {
          'turnCompleted': true,
          'expireTemporaryBuffs': true,
          ...eventPayload,
          'turnId': turn.id,
          'messageId': message.id,
          'swipeIndex': candidateIndex,
        },
      ),
    );
    final variables = VariableValues(
      _changes(overrides, context, result.variables),
    ).entries;
    final once = {...acceptedOnce, ...result.newlyEmittedOnceIds}.toList()
      ..sort();
    if (once.length > 4096) throw const FormatException('规则去重状态超出预算');
    final rewrittenText = result.outputRewrites.isEmpty
        ? message.mes
        : RuleEngine.applyOutputRewrites(message.mes, result.outputRewrites);
    final effectiveStream = rewrittenText == message.mes
        ? stream
        : stream.withMessageText(message.id, rewrittenText, candidateId: candidateId);
    final effectiveMessage = effectiveStream.messageAt(
      effectiveStream.indexOfId(message.id),
    )!;
    final effectivePath = rewrittenText == message.mes
        ? path
        : _pathsThrough(effectiveStream, turnIndex).canonical;
    final branch = <String, Object?>{
      'path': effectivePath,
      'packVersion': pack.version,
      'variables': variables,
      'sources': {
        for (final key in variables.keys)
          if (sources.containsKey(key)) key: sources[key],
      },
      'onceIds': once,
    };
    final updated = ChatMessageRecord(
      id: effectiveMessage.id,
      role: effectiveMessage.role,
      name: effectiveMessage.name,
      hidden: effectiveMessage.hidden,
      mes: effectiveMessage.mes,
      createdAt: effectiveMessage.createdAt,
      swipes: effectiveMessage.swipes,
      candidateIds: effectiveMessage.candidateIds,
      swipeId: effectiveMessage.swipeId,
      variables: effectiveMessage.variables,
      extra: effectiveMessage.extra,
      swipeInfo: [
        for (final (index, info) in effectiveMessage.swipeInfo.indexed)
          if (index == candidateIndex) {...info, metadataKey: branch} else info,
      ],
    );
    final appendedRecords = _buildInsertedRecords(
      session,
      result.insertedMessages,
      prefix: 'rule:${turn.id}:$candidateIndex',
      existingIds: {for (final item in effectiveStream.messages) item.id},
    );
    final oldState = _asMap(stream.chatMetadata[metadataKey]);
    // 最终发布门与持久会话授权同刻复核，过期授权不写入规则状态。
    if (isAuthorized != null && !isAuthorized()) {
      return empty;
    }
    session.replaceMessageStream(
      effectiveStream.copyWith(
        messages: [
          for (final item in effectiveStream.messages)
            if (item.id == updated.id) updated else item,
          ...appendedRecords,
        ],
        chatMetadata: {
          ...effectiveStream.chatMetadata,
          // 保留旧调用者读取的字段；新求值以候选记录为准。
          metadataKey: {
            ...oldState,
            'packVersion': pack.version,
            'variables': variables,
            'onceIds': once,
            'branchVersion': 1,
            'legacy': oldState['branchVersion'] == 1
                ? _asMap(oldState['legacy'])
                : oldState,
          },
        },
      ),
    );
    return (
      notices: List<String>.unmodifiable([...beforeNotices, ...result.notices]),
      generationRequests: result.generationRequests,
    );
  }

  static List<ChatMessageRecord> _buildInsertedRecords(
    ChatSession session,
    List<RuleInsertedMessage> inserted, {
    required String prefix,
    required Set<String> existingIds,
  }) {
    if (inserted.isEmpty) return const [];
    final now = DateTime.now().toUtc();
    final records = <ChatMessageRecord>[];
    for (final (index, item) in inserted.indexed) {
      final id = '$prefix:$index';
      if (existingIds.contains(id)) continue;
      final role = switch (item.role) {
        'user' => ChatMessageRole.user,
        'assistant' => ChatMessageRole.assistant,
        _ => ChatMessageRole.system,
      };
      final name = switch (role) {
        ChatMessageRole.assistant => session.character.name,
        ChatMessageRole.user => session.persona?.name ?? 'User',
        ChatMessageRole.system => 'System',
      };
      records.add(
        ChatMessageRecord(
          id: id,
          role: role,
          name: name,
          hidden: false,
          mes: item.content,
          createdAt: now,
          swipes: [item.content],
          candidateIds: ['candidate-$id-0'],
          swipeId: 0,
          variables: const [{}],
          extra: {'source': 'nyx_rule', 'ruleId': item.ruleId},
          swipeInfo: const [{}],
        ),
      );
    }
    return records;
  }

  static int _readPackVersion(Map<String, Object?> state) {
    final raw = state['packVersion'];
    return raw is int && raw >= 1 ? raw : 1;
  }

  static ({ChatMessageRecord record, String path})?
  _latestActiveAssistantAnchor(ChatMessageStream stream) {
    final projected = {
      for (final link in stream.turnLinks) link.state.id: link.state,
    };
    var path = '';
    var legacyPath = '';
    ({ChatMessageRecord record, String path})? last;
    for (final entry in stream.projectEntries()) {
      final link = entry.turn;
      final paths = _advancePaths(path, legacyPath, entry, projected);
      path = paths.canonical;
      legacyPath = paths.legacy;
      if (entry.record.role != ChatMessageRole.assistant ||
          (link != null &&
              link.state.assistantVisibility ==
                  ChatMessageVisibility.deleted)) {
        continue;
      }
      last = (record: entry.record, path: path);
    }
    return last;
  }

  static Map<String, Object?> _asMap(Object? value) =>
      value is Map<String, Object?> ? value : const {};

  static Set<String> _readOnce(Map<String, Object?> state) {
    final raw = state['onceIds'];
    return raw is List<Object?>
        ? raw.whereType<String>().take(4096).toSet()
        : <String>{};
  }

  static Map<String, Object?> _applicableOverrides(
    Map<String, Object?> state,
    Map<String, Object?> sources,
  ) {
    final variables = VariableValues(_asMap(state['variables'])).entries;
    if (!state.containsKey('sources')) return variables;
    final previous = _asMap(state['sources']);
    return {
      for (final entry in variables.entries)
        if (previous.containsKey(entry.key) == sources.containsKey(entry.key) &&
            _same(previous[entry.key], sources[entry.key]))
          entry.key: entry.value,
    };
  }

  /// Replays branch state in canonical stream order. Turn projections remain
  /// useful for released variable ranges, but they must not define which messages exist.
  static Map<String, Object?> _selectedState(
    ChatMessageStream stream, {
    int? endBefore,
    String? boundaryTurnId,
  }) {
    final root = _asMap(stream.chatMetadata[metadataKey]);
    // Metadata written before the stream branch format remains authoritative.
    if (root['branchVersion'] != 1) return root;
    var state = _asMap(root['legacy']);
    final boundary =
        boundaryTurnId ??
        (endBefore == null ||
                endBefore < 0 ||
                endBefore >= stream.turnLinks.length
            ? null
            : stream.turnLinks[endBefore].state.id);
    final projected = {
      for (final link in stream.turnLinks) link.state.id: link.state,
    };
    var path = '';
    var legacyPath = '';
    for (final entry in stream.projectEntries()) {
      final link = entry.turn;
      if (boundary != null &&
          link?.state.id == boundary &&
          link?.assistantMessageId == entry.record.id) {
        break;
      }
      final paths = _advancePaths(path, legacyPath, entry, projected);
      path = paths.canonical;
      legacyPath = paths.legacy;
      if (entry.record.role != ChatMessageRole.assistant ||
          (link != null &&
              link.state.assistantVisibility ==
                  ChatMessageVisibility.deleted)) {
        continue;
      }
      final candidate = _asMap(entry.record.selectedInfo[metadataKey]);
      // 旧 branchVersion=1 记录使用槽号路径；新记录使用稳定候选 ID。
      if (candidate['path'] == path || candidate['path'] == legacyPath) {
        state = candidate;
      }
    }
    return state;
  }

  /// Returns the path at a turn's canonical assistant message, including any
  /// independent stream entries that precede it.
  static ({String canonical, String legacy}) _pathsThrough(
    ChatMessageStream stream,
    int end,
  ) {
    final target = stream.turnLinks[end].state.id;
    final projected = {
      for (final link in stream.turnLinks) link.state.id: link.state,
    };
    var paths = (canonical: '', legacy: '');
    for (final entry in stream.projectEntries()) {
      final link = entry.turn;
      paths = _advancePaths(paths.canonical, paths.legacy, entry, projected);
      if (link?.state.id == target &&
          link?.assistantMessageId == entry.record.id) {
        return paths;
      }
    }
    return paths;
  }

  static ({String canonical, String legacy}) _advancePaths(
    String canonicalParent,
    String legacyParent,
    ChatMessageStreamEntry entry,
    Map<String, ChatTurn> projected,
  ) {
    final link = entry.turn;
    if (link == null) {
      // Legacy branchVersion=1 never hashed independent records; keep that
      // replay path intact while the canonical path now includes the record.
      return (
        canonical: _nextMessagePath(canonicalParent, entry.record),
        legacy: legacyParent,
      );
    }
    if (link.assistantMessageId != entry.record.id) {
      return (canonical: canonicalParent, legacy: legacyParent);
    }
    final turn = projected[link.state.id] ?? link.state;
    return (
      canonical: _nextPath(canonicalParent, turn, entry.record),
      legacy: _nextLegacyPath(legacyParent, turn),
    );
  }

  static String _nextPath(
    String parent,
    ChatTurn turn,
    ChatMessageRecord message,
  ) {
    final candidateId = message.candidateIds[message.swipeId];
    final migratedPrefix = 'candidate-${message.id}-';
    // 旧规则路径使用迁移时的槽号；从稳定 ID 读取原槽，避免候选移动后重算身份。
    final legacySlot = candidateId.startsWith(migratedPrefix)
        ? int.tryParse(candidateId.substring(migratedPrefix.length))
        : null;
    final Object identity =
        legacySlot != null &&
            legacySlot >= 0 &&
            legacySlot < ChatTurn.maxReplies &&
            candidateId == '$migratedPrefix$legacySlot'
        ? legacySlot
        : candidateId;
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              parent,
              turn.id,
              identity,
              message.mes,
              turn.assistantVisibility.name,
              [
                for (final range
                    in turn.replies[turn.selectedReply].variableReleaseRanges)
                  [range.start, range.end],
              ],
            ]),
          ),
        )
        .toString();
  }

  static String _nextLegacyPath(String parent, ChatTurn turn) => sha256
      .convert(
        utf8.encode(
          jsonEncode([
            parent,
            turn.id,
            turn.selectedReply,
            turn.assistantText,
            turn.assistantVisibility.name,
            [
              for (final range
                  in turn.replies[turn.selectedReply].variableReleaseRanges)
                [range.start, range.end],
            ],
          ]),
        ),
      )
      .toString();

  static String _nextMessagePath(String parent, ChatMessageRecord message) {
    final candidateId = message.candidateIds[message.swipeId];
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              parent,
              'message',
              message.id,
              message.role.name,
              candidateId,
              message.mes,
              message.hidden,
            ]),
          ),
        )
        .toString();
  }

  static Map<String, Object?> _changes(
    Map<String, Object?> previous,
    Map<String, Object?> input,
    Map<String, Object?> output,
  ) => {
    ...previous,
    for (final entry in output.entries)
      if (!input.containsKey(entry.key) ||
          !_same(input[entry.key], entry.value))
        entry.key: entry.value,
  };

  static bool _same(Object? a, Object? b) {
    if (identical(a, b)) return true;
    if (a is Map<String, Object?> && b is Map<String, Object?>) {
      return a.length == b.length &&
          a.entries.every(
            (entry) =>
                b.containsKey(entry.key) && _same(entry.value, b[entry.key]),
          );
    }
    if (a is List<Object?> && b is List<Object?>) {
      return a.length == b.length &&
          [for (var i = 0; i < a.length; i++) i]
              .every((i) => _same(a[i], b[i]));
    }
    return a == b;
  }
}
