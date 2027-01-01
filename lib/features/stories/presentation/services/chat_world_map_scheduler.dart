// 互动地图与人物关系图谱调度器：自动融合会话正文、上下文摘要、长期记忆、剧情剧本与记忆表格，并与 SQLite 表格双向联动。
import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:nyx/core/storage/sqlite_document_store.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/models/tables/table_batch.dart';
import 'package:nyx/domain/models/tables/table_row.dart';
import 'package:nyx/domain/models/tables/table_schema.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/tables/domain/repositories/table_repository.dart';
import 'package:nyx/features/tables/domain/services/table_preset_schemas.dart';
import 'package:nyx/features/tables/domain/services/table_prompt_formatter.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

import '../../domain/models/chat_generation_signal.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/models/chat_world_map.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';
import '../../domain/services/chat_route_allocation.dart';
import '../../domain/services/chat_usage_purpose.dart';
import '../../domain/services/chat_worldbook_tokenizer_provider.dart';
import '../view_models/chat_session_settings_token.dart';
import 'session_operation_coordinator.dart';

final class ChatWorldMapScheduler extends ChangeNotifier {
  ChatWorldMapScheduler({
    required this._connections,
    required this._generation,
    required this._tokenizerProvider,
    required this._session,
    required this._captureSettings,
    required this._isSettingsCurrent,
    required this._isIdle,
    required this._runOperation,
    required this._saveMap,
    this._memory,
    this._tables,
  });

  final ModelConnectionRepository _connections;
  final ChatGenerationRepository _generation;
  final ChatWorldbookTokenizerProvider _tokenizerProvider;
  final ChatSession? Function() _session;
  final ChatSessionSettingsToken? Function() _captureSettings;
  final bool Function(ChatSessionSettingsToken) _isSettingsCurrent;
  final bool Function() _isIdle;
  final Future<SessionOperationOutcome> Function(
    ChatSession,
    ChatTurn,
    String,
    Future<bool> Function(), {
    required bool allowRunningRecovery,
  }) _runOperation;
  final Future<bool> Function(
    ChatSession,
    ChatWorldMap,
    int,
    bool Function(),
  ) _saveMap;
  final MemoryRepository? _memory;
  final TableRepository? _tables;

  final _attemptedSilentKey = <String, String>{};
  final _databaseEpoch = <String, int>{};
  final _syncedDatabaseEpoch = <String, int>{};
  final _tableWrites = <(String, String, int)>{};
  _MapSyncRun? _run;
  String? _lastError;
  String? _errorSessionId;
  bool _polling = false;
  bool _disposed = false;

  bool get running =>
      _run != null && !_run!.cancelled && _run!.sessionId == _session()?.id;

  bool get canSync {
    final session = _session();
    return !_disposed &&
        session != null &&
        !session.dirty &&
        !session.saving &&
        !session.saveFailed &&
        _captureSettings() != null &&
        _isIdle() &&
        _run == null;
  }

  String? get lastError => _errorSessionId == _session()?.id ? _lastError : null;

  /// 切换同步方式（按需手动 / 静默后台）并落盘。
  Future<bool> setSyncMode(ChatWorldMapSyncMode mode) async {
    final session = _session();
    final token = _captureSettings();
    if (session == null || token == null || _disposed) return false;
    if (session.worldMap.syncMode == mode) return true;
    if (!_isIdle() || session.saving) return false;
    cancel();
    final expectedRevision = session.revision;
    final candidate = session.worldMap.copyWith(syncMode: mode);
    _attemptedSilentKey.remove(session.id);
    _clearError(session.id);
    final saved = await _saveMap(
      session,
      candidate,
      expectedRevision,
      () =>
          !_disposed &&
          identical(_session(), session) &&
          _isSettingsCurrent(token),
    );
    if (!saved && _isSettingsCurrent(token)) {
      _setError(session.id, '无法保存同步方式，请稍后重试。');
    }
    _notify();
    if (saved && mode == ChatWorldMapSyncMode.silent) {
      scheduleIfSilent();
    }
    return saved;
  }

  /// 立即按当前会话配置同步地图与人物关系图谱。
  Future<bool> syncNow() async {
    if (!canSync) return false;
    final session = _session();
    final token = _captureSettings();
    if (session == null || token == null) return false;
    _clearError(session.id);
    return _startSync(session: session, token: token, manual: true);
  }

  Future<SessionOperationOutcome> resumePendingSync(
    ChatSession session,
    String scope, {
    bool reconcileOnly = false,
  }) async {
    final token = _captureSettings();
    final epoch = _databaseEpoch[session.id] ?? 0;
    final revision = session.revision;
    bool current() =>
        !_disposed &&
        token != null &&
        identical(_session(), session) &&
        _isSettingsCurrent(token) &&
        session.revision == revision &&
        (_databaseEpoch[session.id] ?? 0) == epoch;
    final latest = _latestCompletedTurn(session);
    if (!current() || latest == null) return SessionOperationOutcome.stale;
    final branch = computeSessionBranchKey(session);
    bool savedMapCurrent() =>
        current() &&
        session.worldMap.matchesTurn(
          turnId: latest.id,
          replyIndex: latest.selectedReply,
        ) &&
        session.worldMap.syncedBranchKey == branch &&
        session.worldMap.syncedOperationScope == scope;
    if (savedMapCurrent()) {
      final outcome = await _runOperation(session, latest, scope, () async {
        return _publishSavedMap(
          session: session,
          worldMap: session.worldMap,
          databaseEpoch: epoch,
          isCurrent: savedMapCurrent,
        );
      }, allowRunningRecovery: true);
      if (savedMapCurrent()) _notify();
      return outcome;
    }
    if (reconcileOnly ||
        !scope.startsWith('silent:') ||
        session.worldMap.syncMode != ChatWorldMapSyncMode.silent) {
      return SessionOperationOutcome.failed;
    }
    final contextBlock = await _buildUnifiedContext(session, isCurrent: current);
    if (!current()) return SessionOperationOutcome.stale;
    if (contextBlock.isEmpty || _silentScope(session, contextBlock) != scope) {
      return SessionOperationOutcome.failed;
    }
    _attemptedSilentKey.remove(session.id);
    _syncedDatabaseEpoch[session.id] = -1;
    return SessionOperationOutcome.deferred;
  }

  static String _silentScope(ChatSession session, String contextBlock) {
    final input = jsonEncode([session.worldMap.syncedAtIso, contextBlock]);
    return 'silent:${sha256.convert(utf8.encode(input))}';
  }

  /// 仅在当前会话开启静默同步时安排后台检查。
  void scheduleIfSilent() {
    if (_polling || _disposed) return;
    _polling = true;
    scheduleMicrotask(() {
      _polling = false;
      _pollSilent();
    });
  }

  /// 外部修改 SQLite 记忆表格后通知图谱调度器，允许在静默模式下重新联动。
  void notifyDatabaseChanged(
    String sessionId, [
    String? tableId,
    int? revision,
  ]) {
    if (_disposed || _tableWrites.remove((sessionId, tableId, revision))) {
      return;
    }
    _databaseEpoch.update(sessionId, (value) => value + 1, ifAbsent: () => 1);
    _attemptedSilentKey.remove(sessionId);
    final run = _run;
    if (run?.sessionId == sessionId) run!.cancel();
    final session = _session();
    if (session != null && session.id == sessionId) {
      scheduleIfSilent();
    }
  }

  void cancel() {
    final run = _run;
    if (run == null || run.cancelled) return;
    run.cancel();
    _notify();
  }

  Future<void> cancelAndWait() async {
    final run = _run;
    if (run == null) return;
    run.cancel();
    try {
      await run.done;
    } catch (_) {}
    _notify();
  }

  void _pollSilent() {
    if (_disposed || _run != null) return;
    final session = _session();
    final token = _captureSettings();
    if (session == null ||
        token == null ||
        session.dirty ||
        session.saving ||
        session.saveFailed ||
        !_isIdle()) {
      return;
    }
    if (session.worldMap.syncMode != ChatWorldMapSyncMode.silent) return;
    final latest = _latestCompletedTurn(session);
    if (latest == null) return;
    final replyIndex = latest.selectedReply;
    final branchKey = computeSessionBranchKey(session);
    final databaseEpoch = _databaseEpoch[session.id] ?? 0;
    if (session.worldMap.matchesTurn(
          turnId: latest.id,
          replyIndex: replyIndex,
        ) &&
        session.worldMap.syncedBranchKey == branchKey &&
        (_syncedDatabaseEpoch[session.id] ?? 0) == databaseEpoch) {
      return;
    }
    final key = '$branchKey:$databaseEpoch';
    if (_attemptedSilentKey[session.id] == key) return;
    unawaited(_startSync(session: session, token: token, manual: false));
  }

  Future<bool> _startSync({
    required ChatSession session,
    required ChatSessionSettingsToken token,
    required bool manual,
  }) async {
    final completer = Completer<void>();
    final run = _MapSyncRun(
      sessionId: session.id,
      databaseEpoch: _databaseEpoch[session.id] ?? 0,
      done: completer.future,
    );
    final attemptedKey = '${computeSessionBranchKey(session)}:${run.databaseEpoch}';
    if (!manual) {
      _attemptedSilentKey[session.id] = attemptedKey;
    }
    _run = run;
    _notify();

    var succeeded = false;
    try {
      succeeded = await _execute(
        run: run,
        session: session,
        token: token,
        manual: manual,
      );
    } catch (error) {
      if (manual && !run.cancelled && identical(_run, run)) {
        _setError(session.id, '同步失败：$error');
      }
    } finally {
      if (identical(_run, run)) _run = null;
      if (!completer.isCompleted) completer.complete();
      _notify();
      if (run.cancelled &&
          run.databaseEpoch == (_databaseEpoch[session.id] ?? 0) &&
          session.worldMap.syncMode == ChatWorldMapSyncMode.silent) {
        _attemptedSilentKey[session.id] = attemptedKey;
      }
      if (run.databaseEpoch != (_databaseEpoch[session.id] ?? 0)) {
        _attemptedSilentKey.remove(session.id);
      }
      scheduleIfSilent();
    }
    return succeeded;
  }

  Future<bool> _execute({
    required _MapSyncRun run,
    required ChatSession session,
    required ChatSessionSettingsToken token,
    required bool manual,
  }) async {
    bool sameSource() =>
        !_disposed &&
        !run.cancelled &&
        identical(_run, run) &&
        run.databaseEpoch == (_databaseEpoch[session.id] ?? 0) &&
        identical(_session(), session) &&
        _isSettingsCurrent(token);

    final expectedRevision = session.revision;
    bool current() => sameSource() && session.revision == expectedRevision;
    if (!current()) return false;
    final latest = _latestCompletedTurn(session);
    final branchKey = latest == null ? null : computeSessionBranchKey(session);
    final contextBlock = await _buildUnifiedContext(
      session,
      isCurrent: current,
    );
    if (!current()) return false;
    if (contextBlock.trim().isEmpty) {
      if (manual) {
        _setError(
          session.id,
          '当前会话还没有可供提取的对话、摘要或记忆数据。',
        );
      }
      return false;
    }

    final configuration = await _connections.loadConfiguration();
    if (!current()) return false;
    final target = _resolveTarget(configuration, session.modelTarget);
    final allocation = ChatRouteAllocation.prepare(
      configuration: configuration.select(target),
      cursors: session.routingCursors,
      tokenizerProvider: _tokenizerProvider,
    );
    if (allocation == null) {
      if (manual) _setError(session.id, '请先配置可用模型后再同步图谱。');
      return false;
    }

    final prompt = _buildPrompt(
      session: session,
      contextBlock: contextBlock,
    );
    final scope = manual
        ? 'manual:${DateTime.now().microsecondsSinceEpoch}'
        : _silentScope(session, contextBlock);
    Future<bool> execute() async {
      if (!current() || !_isIdle()) return false;
      final service = ChatGenerationService(_generation);
      run.onCancel = service.dispose;
      try {
        final result = await runWithUsagePurpose(UsagePurpose.summary, () async {
          final operation = service.start(
            targetTurnId: 'world-map-sync',
            plan: allocation.plan,
            messages: prompt,
            sampling: const SamplingParameters(maxTokens: 8192, temperature: 0.2),
            isCurrent: current,
            onAttempts: (_) {},
          );
          final signalSub = operation.signals.listen((_) {});
          try {
            return await operation.result;
          } finally {
            await signalSub.cancel();
          }
        });
        if (!current()) return false;
        final rawText = result.text?.trim() ?? '';
        if (result.kind != ChatGenerationResultKind.completed ||
            rawText.isEmpty) {
          if (manual) {
            _setError(session.id, '模型未返回有效图谱结果，请稍后重试。');
          }
          return false;
        }
        final parsed = _parseResponse(
          rawText: rawText,
          previous: session.worldMap,
          syncedTurnId: latest?.id,
          syncedReplyIndex: latest?.selectedReply ?? 0,
          syncedBranchKey: branchKey,
          syncedOperationScope: latest == null ? null : scope,
        );
        if (parsed == null) {
          if (manual) {
            _setError(session.id, '未能解析图谱 JSON，请稍后重试。');
          }
          return false;
        }
        if (!current()) return false;
        final saved = await _saveMap(
          session,
          parsed,
          expectedRevision,
          sameSource,
        );
        bool savedMapCurrent() =>
            sameSource() &&
            session.revision == expectedRevision + 1 &&
            identical(session.worldMap, parsed);
        if (!saved || !savedMapCurrent()) return false;
        return await _publishSavedMap(
          session: session,
          worldMap: parsed,
          databaseEpoch: run.databaseEpoch,
          isCurrent: savedMapCurrent,
        );
      } finally {
        run.onCancel = null;
        service.dispose();
      }
    }

    final saved = latest == null
        ? manual && await execute()
        : (await _runOperation(
            session,
            latest,
            scope,
            execute,
            allowRunningRecovery: false,
          )).succeeded;
    if (!saved && manual && sameSource() && lastError == null) {
      _setError(session.id, '同步未完成，请稍后重试。');
    }
    return saved;
  }

  Future<String> _buildUnifiedContext(
    ChatSession session, {
    required bool Function() isCurrent,
  }) async {
    final buffer = StringBuffer();
    final memoryBlock = await _buildMemorySourceContext(session, isCurrent);
    if (!isCurrent()) return '';
    if (memoryBlock.trim().isNotEmpty) {
      buffer.writeln(memoryBlock.trim());
      buffer.writeln();
    }
    final scriptBlock = _buildStoryScriptContext(session);
    if (scriptBlock.trim().isNotEmpty) {
      buffer.writeln(scriptBlock.trim());
      buffer.writeln();
    }
    final sessionBlock = _buildSessionSourceContext(session);
    if (sessionBlock.trim().isNotEmpty) {
      buffer.writeln(sessionBlock.trim());
    }
    return buffer.toString().trim();
  }

  String _buildStoryScriptContext(ChatSession session) {
    final script = session.storyScript;
    if (!script.hasContent) return '';
    final buffer = StringBuffer();
    buffer.writeln('【剧情大纲与分幕】');
    final outline = script.outline.trim();
    if (outline.isNotEmpty) {
      buffer.writeln('大纲：${_safePrefix(outline, 1000)}');
    }
    for (final beat in script.beats.take(12)) {
      final marker = beat.done
          ? '[已完成]'
          : (beat.id == script.currentBeatId ? '[当前]' : '[待推进]');
      final title = beat.title.trim();
      final goal = beat.goal.trim();
      if (title.isEmpty && goal.isEmpty) continue;
      final line = goal.isEmpty
          ? '$marker $title'
          : (title.isEmpty ? '$marker $goal' : '$marker $title：$goal');
      buffer.writeln('- ${_safePrefix(line, 240)}');
    }
    return buffer.toString().trimRight();
  }

  Future<bool> _publishSavedMap({
    required ChatSession session,
    required ChatWorldMap worldMap,
    required int databaseEpoch,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) return false;
    try {
      await _syncToDatabaseTables(
        session: session,
        worldMap: worldMap,
        isCurrent: isCurrent,
      );
    } catch (_) {
      if (!isCurrent()) return false;
      _setError(session.id, '图谱已保存，人物或关系表尚未同步。');
      if (worldMap.syncedOperationScope == null) return false;
      _syncedDatabaseEpoch[session.id] = -1;
      _attemptedSilentKey[session.id] =
          '${computeSessionBranchKey(session)}:$databaseEpoch';
      throw const SessionOperationDeferred();
    }
    if (!isCurrent()) return false;
    _syncedDatabaseEpoch[session.id] = databaseEpoch;
    _clearError(session.id);
    return true;
  }

  Future<void> _syncToDatabaseTables({
    required ChatSession session,
    required ChatWorldMap worldMap,
    required bool Function() isCurrent,
  }) async {
    final tables = _tables;
    if (tables is! TableGuardedWriteRepository || !isCurrent()) return;
    final stream = session.messageStream;
    final activeSwipesByMessageId = {
      for (final message in stream.messages)
        if (!message.hidden) message.id: message.swipeId,
    };
    final turnId = worldMap.syncedTurnId;
    final sourceMessageId = turnId == null
        ? stream.openingMessageId
        : stream.turnLinks
            .where((link) => link.state.id == turnId)
            .firstOrNull
            ?.assistantMessageId;
    final sourceSwipeIndex = activeSwipesByMessageId[sourceMessageId];
    if (sourceMessageId == null || sourceSwipeIndex == null) return;
    await _syncCharactersTable(
      tables: tables,
      sessionId: session.id,
      worldMap: worldMap,
      sourceMessageId: sourceMessageId,
      sourceSwipeIndex: sourceSwipeIndex,
      activeSwipesByMessageId: activeSwipesByMessageId,
      isCurrent: isCurrent,
    );
    if (!isCurrent()) return;
    await _syncRelationshipsTable(
      tables: tables,
      sessionId: session.id,
      worldMap: worldMap,
      sourceMessageId: sourceMessageId,
      sourceSwipeIndex: sourceSwipeIndex,
      activeSwipesByMessageId: activeSwipesByMessageId,
      isCurrent: isCurrent,
    );
  }

  Future<TableDocument?> _ensurePresetTable(
    TableGuardedWriteRepository tables,
    String sessionId,
    String tableId,
    bool Function() isCurrent,
  ) async {
    if (!isCurrent()) return null;
    final existing = await tables.getTable(sessionId, tableId);
    if (!isCurrent()) return null;
    if (existing != null) return existing;
    TableSchema? preset;
    for (final schema in TablePresetSchemas.all) {
      if (schema.id == tableId) {
        preset = schema;
        break;
      }
    }
    if (preset == null) return null;
    final schema = preset;
    return _writeTable(sessionId, tableId, 1, () {
      return tables.createTable(sessionId, schema, canPublish: isCurrent);
    });
  }

  Future<TableDocument> _writeTable(
    String sessionId,
    String tableId,
    int expectedNextRevision,
    Future<TableDocument> Function() write,
  ) async {
    final key = (sessionId, tableId, expectedNextRevision);
    _tableWrites.add(key);
    try {
      return await write();
    } catch (_) {
      if (!_tableWrites.contains(key)) {
        notifyDatabaseChanged(sessionId, tableId, expectedNextRevision);
      }
      rethrow;
    } finally {
      await Future<void>.delayed(Duration.zero);
      _tableWrites.remove(key);
    }
  }

  Future<void> _syncCharactersTable({
    required TableGuardedWriteRepository tables,
    required String sessionId,
    required ChatWorldMap worldMap,
    required String sourceMessageId,
    required int sourceSwipeIndex,
    required Map<String, int> activeSwipesByMessageId,
    required bool Function() isCurrent,
  }) async {
    final nonPlayers = [
      for (final item in worldMap.characters)
        if (!item.isPlayer && item.name.trim().isNotEmpty) item,
    ];
    if (nonPlayers.isEmpty) return;
    final doc = await _ensurePresetTable(
      tables,
      sessionId,
      'characters',
      isCurrent,
    );
    if (doc == null || !isCurrent()) return;
    final locationNameById = {
      for (final loc in worldMap.locations) loc.id: loc.name.trim(),
    };
    final existingByName = <String, TableRowRecord>{};
    for (final row in doc.rows) {
      if (!_isActiveSourceRow(row, activeSwipesByMessageId)) continue;
      final rawName = row.cells['name'];
      if (rawName is String && rawName.trim().isNotEmpty) {
        existingByName[rawName.trim().toLowerCase()] = row;
      }
    }
    final ops = <TableBatchOp>[];
    final seenNames = <String>{};
    for (final character in nonPlayers) {
      final name = character.name.trim();
      final key = name.toLowerCase();
      if (!seenNames.add(key)) continue;
      final locName = character.locationId == null
          ? ''
          : (locationNameById[character.locationId!] ?? '');
      final statusParts = <String>[
        if (locName.isNotEmpty) '位于$locName',
        if (character.attitude.trim().isNotEmpty) character.attitude.trim(),
      ];
      final statusText = statusParts.join(' · ');
      final identity = character.role.trim();
      final notes = character.summary.trim();
      final matched = existingByName[key];
      if (matched == null) {
        ops.add(
          TableBatchOp.insertRow(
            cells: {
              'name': name,
              if (identity.isNotEmpty) 'identity': identity,
              if (statusText.isNotEmpty) 'status': statusText,
              if (notes.isNotEmpty) 'notes': notes,
            },
            sourceMessageId: sourceMessageId,
            sourceSwipeIndex: sourceSwipeIndex,
          ),
        );
      } else if (matched.sourceMessageId == sourceMessageId &&
          matched.sourceSwipeIndex == sourceSwipeIndex) {
        final patch = <String, Object?>{};
        if (identity.isNotEmpty && _emptyCell(matched.cells['identity'])) {
          patch['identity'] = identity;
        }
        if (statusText.isNotEmpty && _emptyCell(matched.cells['status'])) {
          patch['status'] = statusText;
        }
        if (notes.isNotEmpty && _emptyCell(matched.cells['notes'])) {
          patch['notes'] = notes;
        }
        if (patch.isNotEmpty) {
          ops.add(TableBatchOp.updateRow(rowId: matched.rowId, cells: patch));
        }
      }
    }
    if (ops.isEmpty || !isCurrent()) return;
    await _writeTable(sessionId, doc.schema.id, doc.revision + 1, () {
      return tables.applyBatch(
        sessionId,
        doc.schema.id,
        ops,
        expectedRevision: doc.revision,
        canPublish: isCurrent,
      );
    });
  }

  Future<void> _syncRelationshipsTable({
    required TableGuardedWriteRepository tables,
    required String sessionId,
    required ChatWorldMap worldMap,
    required String sourceMessageId,
    required int sourceSwipeIndex,
    required Map<String, int> activeSwipesByMessageId,
    required bool Function() isCurrent,
  }) async {
    if (worldMap.relations.isEmpty) return;
    final charNameById = {
      for (final ch in worldMap.characters) ch.id: ch.name.trim(),
    };
    final validRelations = <({
      String person,
      String target,
      String relation,
      String status,
    })>[];
    for (final rel in worldMap.relations) {
      final person = charNameById[rel.fromId] ?? '';
      final target = charNameById[rel.toId] ?? '';
      if (person.isEmpty || target.isEmpty || person == target) continue;
      validRelations.add((
        person: person,
        target: target,
        relation: rel.label.trim(),
        status: _sentimentLabel(rel.sentiment),
      ));
    }
    if (validRelations.isEmpty) return;
    final doc = await _ensurePresetTable(
      tables,
      sessionId,
      'relationships',
      isCurrent,
    );
    if (doc == null || !isCurrent()) return;
    final existingByPair = <(String, String), TableRowRecord>{};
    for (final row in doc.rows) {
      if (!_isActiveSourceRow(row, activeSwipesByMessageId)) continue;
      final person = row.cells['person'];
      final target = row.cells['target'];
      if (person is String &&
          target is String &&
          person.trim().isNotEmpty &&
          target.trim().isNotEmpty) {
        final key = (person.trim().toLowerCase(), target.trim().toLowerCase());
        existingByPair[key] = row;
      }
    }
    final ops = <TableBatchOp>[];
    final seenPairs = <(String, String)>{};
    for (final item in validRelations) {
      final key = (item.person.toLowerCase(), item.target.toLowerCase());
      if (key.$1 == key.$2 || !seenPairs.add(key)) continue;
      final matched = existingByPair[key];
      if (matched == null) {
        ops.add(
          TableBatchOp.insertRow(
            cells: {
              'person': item.person,
              'target': item.target,
              if (item.relation.isNotEmpty) 'relation': item.relation,
              if (item.status.isNotEmpty) 'status': item.status,
            },
            sourceMessageId: sourceMessageId,
            sourceSwipeIndex: sourceSwipeIndex,
          ),
        );
      } else if (matched.sourceMessageId == sourceMessageId &&
          matched.sourceSwipeIndex == sourceSwipeIndex) {
        final patch = <String, Object?>{};
        if (item.relation.isNotEmpty &&
            _emptyCell(matched.cells['relation'])) {
          patch['relation'] = item.relation;
        }
        if (item.status.isNotEmpty && _emptyCell(matched.cells['status'])) {
          patch['status'] = item.status;
        }
        if (patch.isNotEmpty) {
          ops.add(TableBatchOp.updateRow(rowId: matched.rowId, cells: patch));
        }
      }
    }
    if (ops.isEmpty || !isCurrent()) return;
    await _writeTable(sessionId, doc.schema.id, doc.revision + 1, () {
      return tables.applyBatch(
        sessionId,
        doc.schema.id,
        ops,
        expectedRevision: doc.revision,
        canPublish: isCurrent,
      );
    });
  }

  static bool _emptyCell(Object? value) =>
      value == null || (value is String && value.trim().isEmpty);

  static bool _isActiveSourceRow(
    TableRowRecord row,
    Map<String, int> activeSwipesByMessageId,
  ) {
    final messageId = row.sourceMessageId;
    if (messageId == null) return true;
    final selectedSwipe = activeSwipesByMessageId[messageId];
    return selectedSwipe != null &&
        (row.sourceSwipeIndex == null || row.sourceSwipeIndex == selectedSwipe);
  }

  static String _sentimentLabel(ChatRelationSentiment sentiment) {
    switch (sentiment) {
      case ChatRelationSentiment.friendly:
        return '友善';
      case ChatRelationSentiment.tense:
        return '紧张';
      case ChatRelationSentiment.hostile:
        return '敌对';
      case ChatRelationSentiment.romantic:
        return '亲密';
      case ChatRelationSentiment.neutral:
        return '中立';
    }
  }

  String _buildSessionSourceContext(ChatSession session) {
    final parts = <String>[];
    final opening = session.openingVisibility.includedInHistory
        ? session.openingText.trim()
        : '';
    if (opening.isNotEmpty) {
      parts.add('【开场场景】\n${_safePrefix(opening, 1200)}');
    }
    final completed = [
      for (final turn in session.turns)
        if (turn.status == ChatTurnStatus.complete) turn,
    ];
    final recent = completed.length > 8
        ? completed.sublist(completed.length - 8)
        : completed;
    for (final turn in recent) {
      final userText = turn.userVisibility.includedInHistory
          ? turn.userText.trim()
          : '';
      final assistantText = turn.assistantVisibility.includedInHistory
          ? turn.assistantText.trim()
          : '';
      if (userText.isEmpty && assistantText.isEmpty) continue;
      final lines = <String>[];
      if (userText.isNotEmpty) {
        lines.add('玩家：${_safePrefix(userText, 500)}');
      }
      if (assistantText.isNotEmpty) {
        lines.add(
          '${session.displayCharacterName}：${_safePrefix(assistantText, 1200)}',
        );
      }
      parts.add(lines.join('\n'));
    }
    return parts.join('\n\n');
  }

  Future<String> _buildMemorySourceContext(
    ChatSession session,
    bool Function() isCurrent,
  ) async {
    final parts = <String>[];
    final compactionSummary = session.compaction
        .validatedFor(session.turns)
        .summary
        .trim();
    if (compactionSummary.isNotEmpty) {
      parts.add('【上下文压缩摘要】\n${_safePrefix(compactionSummary, 2400)}');
    }
    final memory = _memory;
    if (memory != null) {
      try {
        final entries = await memory.loadEntries(session.id);
        if (!isCurrent()) return '';
        final enabled = [
          for (final entry in entries)
            if (entry.enabled && entry.content.trim().isNotEmpty) entry,
        ];
        if (enabled.isNotEmpty) {
          final recentEntries = enabled.take(12).toList();
          final buffer = StringBuffer('【摘要记忆】\n');
          for (final MemoryEntry entry in recentEntries) {
            buffer.writeln('- ${_safePrefix(entry.content.trim(), 400)}');
          }
          parts.add(buffer.toString().trimRight());
        }
      } catch (_) {}
    }
    if (!isCurrent()) return '';
    final tables = _tables;
    if (tables != null) {
      try {
        final docs = await tables.listTables(session.id);
        if (!isCurrent()) return '';
        final activeSwipesByMessageId = <String, int>{
          for (final message in session.messageStream.messages)
            if (!message.hidden) message.id: message.swipeId,
        };
        final formatted = const TablePromptFormatter().format(
          docs,
          activeSwipesByMessageId: activeSwipesByMessageId,
        );
        final tableChunks = <String>[
          if (formatted.systemText.trim().isNotEmpty)
            formatted.systemText.trim(),
          for (final note in formatted.depthNotes)
            if (note.text.trim().isNotEmpty) note.text.trim(),
        ];
        if (tableChunks.isNotEmpty) {
          final combined = _safePrefix(tableChunks.join('\n\n'), 2400);
          parts.add('【记忆表格】\n$combined');
        }
      } on MissingPluginException {
        // 单元测试或无插件环境忽略表格读取
      } on SqliteStoreException {
        // 存储异常时降级跳过表格
      } on TableRepositoryException {
        // 表格仓库异常时降级跳过
      } on UnsupportedError {
        // 当前平台不支持表格读取时跳过
      } catch (_) {}
    }
    return parts.join('\n\n');
  }

  List<ChatMessage> _buildPrompt({
    required ChatSession session,
    required String contextBlock,
  }) {
    final existing = session.worldMap;
    final existingTurnId = existing.syncedTurnId;
    final mayReusePrevious =
        existing.syncedBranchKey != null &&
        existingTurnId != null &&
        existing.syncedBranchKey ==
            computeSessionBranchKey(session, throughTurnId: existingTurnId);
    final existingJson = existing.hasData && mayReusePrevious
        ? jsonEncode({
            'sceneNote': existing.sceneNote,
            'locations': [
              for (final loc in existing.locations)
                {
                  'id': loc.id,
                  'name': loc.name,
                  'summary': loc.summary,
                  'isCurrent': loc.isCurrent,
                  'tags': loc.tags,
                },
            ],
            'routes': [
              for (final route in existing.routes)
                {
                  'fromId': route.fromId,
                  'toId': route.toId,
                  'label': route.label,
                },
            ],
            'characters': [
              for (final ch in existing.characters)
                {
                  'id': ch.id,
                  'name': ch.name,
                  'role': ch.role,
                  'locationId': ch.locationId,
                  'attitude': ch.attitude,
                  'summary': ch.summary,
                  'isPlayer': ch.isPlayer,
                },
            ],
            'relations': [
              for (final rel in existing.relations)
                {
                  'fromId': rel.fromId,
                  'toId': rel.toId,
                  'label': rel.label,
                  'sentiment': rel.sentiment.name,
                },
            ],
          })
        : 'null';

    const systemPrompt =
        '你是互动文字冒险的「世界地图与人物关系提取器」。'
        '请根据提供的剧情或记忆，增量维护一份结构化 JSON，不要输出任何额外说明或 Markdown 以外的文字。\n'
        '输出必须是单个紧凑的合法 JSON 对象（不换行缩进，每条 summary 限 25 字内），结构如下：\n'
        '{\n'
        '  "sceneNote": "一句话概括当前局势与所处位置（不超过80字）",\n'
        '  "locations": [\n'
        '    {"id": "loc_1", "name": "地点名", "summary": "简短描述", "isCurrent": true, "tags": ["标签1"]}\n'
        '  ],\n'
        '  "routes": [\n'
        '    {"fromId": "loc_1", "toId": "loc_2", "label": "通道/方向说明"}\n'
        '  ],\n'
        '  "characters": [\n'
        '    {"id": "char_player", "name": "玩家名", "role": "身份", "locationId": "loc_1", "attitude": "状态", "summary": "近况", "isPlayer": true},\n'
        '    {"id": "char_1", "name": "角色名", "role": "身份", "locationId": "loc_1", "attitude": "对玩家态度", "summary": "近况与动机", "isPlayer": false}\n'
        '  ],\n'
        '  "relations": [\n'
        '    {"fromId": "char_player", "toId": "char_1", "label": "关系称谓/状态", "sentiment": "friendly|neutral|tense|hostile|romantic"}\n'
        '  ]\n'
        '}\n'
        '规则：\n'
        '1. 保留已有图谱中仍有效的地点、人物与关系，复用相同 id，仅更新变化并补充新出现的地点与人物。\n'
        '2. 恰好一个地点设置 "isCurrent": true（当前所在地点）。\n'
        '3. 地点最多 8 个、人物最多 8 个；routes 只引用存在的 location id；relations 只引用存在的 character id。\n'
        '4. 只提取文本中明确出现或合理推知的事实，不要编造无关角色。';

    final userPrompt =
        '角色/世界：${session.displayCharacterName}\n'
        '同步来源：综合上下文（会话正文、摘要、长期记忆、剧情大纲与数据库表格）\n'
        '已有图谱：$existingJson\n\n'
        '待同步文本：\n$contextBlock\n\n'
        '请直接输出更新后的 JSON 对象。';

    return [
      const ChatMessage(role: ChatMessageRole.system, content: systemPrompt),
      ChatMessage(role: ChatMessageRole.user, content: userPrompt),
    ];
  }

  ChatWorldMap? _parseResponse({
    required String rawText,
    required ChatWorldMap previous,
    required String? syncedTurnId,
    required int syncedReplyIndex,
    required String? syncedBranchKey,
    required String? syncedOperationScope,
  }) {
    final decoded = _extractJsonMap(rawText);
    if (decoded == null) return null;

    final sceneNote = _clampText(
      _stringOf(decoded['sceneNote']),
      ChatWorldMap.maxSceneNoteChars,
    );

    final locations = <ChatMapLocation>[];
    final locationIds = <String>{};
    final rawLocations = decoded['locations'];
    if (rawLocations is List) {
      for (final item in rawLocations) {
        if (locations.length >= ChatWorldMap.maxLocations) break;
        if (item is! Map) continue;
        final id = _clampText(_stringOf(item['id']), ChatMapLocation.maxIdChars);
        final name = _clampText(
          _stringOf(item['name']),
          ChatMapLocation.maxNameChars,
        );
        if (id.isEmpty || name.isEmpty || !locationIds.add(id)) continue;
        final summary = _clampText(
          _stringOf(item['summary']),
          ChatMapLocation.maxSummaryChars,
        );
        final isCurrent = item['isCurrent'] == true;
        final tags = <String>[];
        if (item['tags'] is List) {
          for (final rawTag in item['tags'] as List) {
            if (tags.length >= ChatMapLocation.maxTags) break;
            final tag = _clampText(
              _stringOf(rawTag),
              ChatMapLocation.maxTagChars,
            );
            if (tag.isNotEmpty && !tags.contains(tag)) tags.add(tag);
          }
        }
        locations.add(
          ChatMapLocation(
            id: id,
            name: name,
            summary: summary,
            isCurrent: isCurrent,
            tags: List<String>.unmodifiable(tags),
          ),
        );
      }
    }

    if (locations.isNotEmpty && !locations.any((item) => item.isCurrent)) {
      locations[0] = locations[0].copyWith(isCurrent: true);
    }

    final routes = <ChatMapRoute>[];
    final routePairs = <String>{};
    final rawRoutes = decoded['routes'];
    if (rawRoutes is List) {
      for (final item in rawRoutes) {
        if (routes.length >= ChatWorldMap.maxRoutes) break;
        if (item is! Map) continue;
        final fromId = _clampText(
          _stringOf(item['fromId']),
          ChatMapLocation.maxIdChars,
        );
        final toId = _clampText(
          _stringOf(item['toId']),
          ChatMapLocation.maxIdChars,
        );
        if (fromId.isEmpty ||
            toId.isEmpty ||
            fromId == toId ||
            !locationIds.contains(fromId) ||
            !locationIds.contains(toId)) {
          continue;
        }
        final pairKey = fromId.compareTo(toId) <= 0
            ? '$fromId::$toId'
            : '$toId::$fromId';
        if (!routePairs.add(pairKey)) continue;
        final label = _clampText(
          _stringOf(item['label']),
          ChatMapRoute.maxLabelChars,
        );
        routes.add(ChatMapRoute(fromId: fromId, toId: toId, label: label));
      }
    }

    final characters = <ChatMapCharacter>[];
    final characterIds = <String>{};
    final rawCharacters = decoded['characters'];
    if (rawCharacters is List) {
      for (final item in rawCharacters) {
        if (characters.length >= ChatWorldMap.maxCharacters) break;
        if (item is! Map) continue;
        final id = _clampText(
          _stringOf(item['id']),
          ChatMapCharacter.maxIdChars,
        );
        final name = _clampText(
          _stringOf(item['name']),
          ChatMapCharacter.maxNameChars,
        );
        if (id.isEmpty || name.isEmpty || !characterIds.add(id)) continue;
        final rawLocationId = _clampText(
          _stringOf(item['locationId']),
          ChatMapLocation.maxIdChars,
        );
        final locationId = locationIds.contains(rawLocationId)
            ? rawLocationId
            : null;
        characters.add(
          ChatMapCharacter(
            id: id,
            name: name,
            role: _clampText(
              _stringOf(item['role']),
              ChatMapCharacter.maxRoleChars,
            ),
            locationId: locationId,
            attitude: _clampText(
              _stringOf(item['attitude']),
              ChatMapCharacter.maxAttitudeChars,
            ),
            summary: _clampText(
              _stringOf(item['summary']),
              ChatMapCharacter.maxSummaryChars,
            ),
            isPlayer: item['isPlayer'] == true,
          ),
        );
      }
    }

    final relations = <ChatMapRelation>[];
    final relationPairs = <String>{};
    final rawRelations = decoded['relations'];
    if (rawRelations is List) {
      for (final item in rawRelations) {
        if (relations.length >= ChatWorldMap.maxRelations) break;
        if (item is! Map) continue;
        final fromId = _clampText(
          _stringOf(item['fromId']),
          ChatMapCharacter.maxIdChars,
        );
        final toId = _clampText(
          _stringOf(item['toId']),
          ChatMapCharacter.maxIdChars,
        );
        final label = _clampText(
          _stringOf(item['label']),
          ChatMapRelation.maxLabelChars,
        );
        if (fromId.isEmpty ||
            toId.isEmpty ||
            fromId == toId ||
            label.isEmpty ||
            !characterIds.contains(fromId) ||
            !characterIds.contains(toId)) {
          continue;
        }
        final pairKey = '$fromId::$toId::$label';
        if (!relationPairs.add(pairKey)) continue;
        relations.add(
          ChatMapRelation(
            fromId: fromId,
            toId: toId,
            label: label,
            sentiment: _parseSentiment(_stringOf(item['sentiment'])),
          ),
        );
      }
    }

    if (locations.isEmpty && characters.isEmpty && sceneNote.isEmpty) {
      return null;
    }

    final result = ChatWorldMap(
      syncMode: previous.syncMode,
      syncedTurnId: syncedTurnId,
      syncedReplyIndex: syncedReplyIndex,
      syncedAtIso: DateTime.now().toUtc().toIso8601String(),
      syncedBranchKey: syncedBranchKey,
      syncedOperationScope: syncedOperationScope,
      sceneNote: sceneNote,
      locations: List<ChatMapLocation>.unmodifiable(locations),
      routes: List<ChatMapRoute>.unmodifiable(routes),
      characters: List<ChatMapCharacter>.unmodifiable(characters),
      relations: List<ChatMapRelation>.unmodifiable(relations),
    );
    return result.isValid ? result : null;
  }

  ModelTarget? _resolveTarget(
    ModelConfiguration configuration,
    ModelTarget? sessionTarget,
  ) {
    final assigned = configuration.purposeTargets[ModelUsagePurpose.decision];
    if (assigned != null && configuration.contains(assigned)) return assigned;
    return sessionTarget ?? configuration.currentTarget;
  }

  static ChatTurn? _latestCompletedTurn(ChatSession session) {
    for (final turn in session.turns.reversed) {
      if (turn.status == ChatTurnStatus.complete) return turn;
    }
    return null;
  }

  static Map<String, Object?>? _extractJsonMap(String raw) {
    final stripped = raw
        .replaceAll(
          RegExp(
            r'<(think|thinking|thought)>[\s\S]*?</\1>',
            caseSensitive: false,
          ),
          '',
        )
        .trim();
    final trimmed = stripped.isNotEmpty ? stripped : raw.trim();
    final direct = _tryDecodeMap(trimmed);
    if (direct != null) return direct;
    for (final match in RegExp(
      r'```(?:json)?\s*([\s\S]*?)```',
      caseSensitive: false,
    ).allMatches(trimmed)) {
      final candidate = _tryDecodeMap(match.group(1)?.trim() ?? '');
      if (candidate != null) return candidate;
    }
    var searchFrom = 0;
    while (searchFrom < trimmed.length) {
      final start = trimmed.indexOf('{', searchFrom);
      if (start < 0) break;
      final candidate = _extractBalancedJsonObject(trimmed, start);
      if (candidate != null) {
        final map = _tryDecodeMap(candidate);
        if (map != null) return map;
      }
      searchFrom = start + 1;
    }
    return null;
  }

  static String? _extractBalancedJsonObject(String input, int start) {
    var depth = 0;
    var inString = false;
    var escaped = false;
    for (var i = start; i < input.length; i++) {
      final unit = input.codeUnitAt(i);
      if (inString) {
        if (escaped) {
          escaped = false;
        } else if (unit == 0x5C) {
          escaped = true;
        } else if (unit == 0x22) {
          inString = false;
        }
        continue;
      }
      if (unit == 0x22) {
        inString = true;
      } else if (unit == 0x7B) {
        depth++;
      } else if (unit == 0x7D) {
        depth--;
        if (depth == 0) return input.substring(start, i + 1);
      }
    }
    return null;
  }

  static Map<String, Object?>? _tryDecodeMap(String input) {
    if (input.isEmpty) return null;
    try {
      final value = jsonDecode(input);
      if (value is Map<String, dynamic>) {
        return value.cast<String, Object?>();
      }
    } catch (_) {}
    return null;
  }

  static ChatRelationSentiment _parseSentiment(String raw) {
    switch (raw.toLowerCase()) {
      case 'friendly':
      case 'ally':
      case 'trust':
        return ChatRelationSentiment.friendly;
      case 'tense':
      case 'rival':
      case 'cautious':
        return ChatRelationSentiment.tense;
      case 'hostile':
      case 'enemy':
        return ChatRelationSentiment.hostile;
      case 'romantic':
      case 'love':
        return ChatRelationSentiment.romantic;
      default:
        return ChatRelationSentiment.neutral;
    }
  }

  static String _stringOf(Object? value) =>
      value is String ? value.trim() : '';

  static String _clampText(String value, int maxChars) {
    final cleaned = value.replaceAll(RegExp(r'\s+'), ' ').trim();
    return _safePrefix(cleaned, maxChars);
  }

  static String _safePrefix(String value, int maxCodeUnits) {
    if (value.length <= maxCodeUnits) return value;
    var end = maxCodeUnits;
    if (end > 0) {
      final last = value.codeUnitAt(end - 1);
      if (last >= 0xD800 && last <= 0xDBFF) end--;
    }
    return value.substring(0, end);
  }

  void _setError(String sessionId, String message) {
    _errorSessionId = sessionId;
    _lastError = message;
  }

  void _clearError(String sessionId) {
    if (_errorSessionId != sessionId) return;
    _errorSessionId = null;
    _lastError = null;
  }

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    final run = _run;
    _run = null;
    run?.cancel();
    super.dispose();
  }
}

final class _MapSyncRun {
  _MapSyncRun({
    required this.sessionId,
    required this.databaseEpoch,
    required this.done,
  });

  final String sessionId;
  final int databaseEpoch;
  final Future<void> done;
  VoidCallback? onCancel;
  bool cancelled = false;

  void cancel() {
    if (cancelled) return;
    cancelled = true;
    onCancel?.call();
  }
}
