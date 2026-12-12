// 后台自动压缩调度器：在上下文占用达到阈值时，将早期完整回合滚动压缩为单条摘要，不污染长期记忆。
import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:nyx/domain/models/sampling_parameters.dart';
import 'package:nyx/domain/services/opaque_id.dart';
import 'package:nyx/features/chat_resources/domain/repositories/resource_catalog_repository.dart';
import 'package:nyx/features/memory/domain/models/memory_entry.dart';
import 'package:nyx/features/memory/domain/repositories/memory_repository.dart';
import 'package:nyx/features/model_settings/domain/models/model_configuration.dart';
import 'package:nyx/features/model_settings/domain/models/model_target.dart';
import 'package:nyx/features/model_settings/domain/models/model_usage_purpose.dart';
import 'package:nyx/features/model_settings/domain/repositories/model_connection_repository.dart';
import 'package:nyx/features/usage_stats/domain/models/usage_record.dart';

import '../../domain/models/chat_compaction.dart';
import '../../domain/models/chat_failure.dart';
import '../../domain/models/chat_generation_signal.dart';
import '../../domain/models/chat_message.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';
import '../../domain/services/chat_route_allocation.dart';
import '../../domain/services/chat_usage_purpose.dart';
import '../../domain/services/chat_worldbook_tokenizer_provider.dart';
import '../view_models/chat_session_settings_token.dart';

typedef ChatCompactionSignal = ({
  String sessionId,
  int estimatedTokens,
  int? promptTokens,
  int droppedHistoryMessages,
});

final class ChatCompactionScheduler extends ChangeNotifier {
  ChatCompactionScheduler({
    required this._connections,
    required this._generation,
    required this._resources,
    this._memory,
    required this._tokenizerProvider,
    required this._defaultReplyTokens,
    required this._session,
    required this._captureSettings,
    required this._isSettingsCurrent,
    required this._isIdle,
    required this._persist,
  });

  final ModelConnectionRepository _connections;
  final ChatGenerationRepository _generation;
  final ResourceCatalogRepository? _resources;
  final MemoryRepository? _memory;
  final ChatWorldbookTokenizerProvider _tokenizerProvider;
  final int _defaultReplyTokens;
  final ChatSession? Function() _session;
  final ChatSessionSettingsToken? Function() _captureSettings;
  final bool Function(ChatSessionSettingsToken) _isSettingsCurrent;
  final bool Function() _isIdle;
  final Future<bool> Function(ChatSession) _persist;

  final _pendingSignals = <String, ChatCompactionSignal>{};
  final _attemptedAtTurnCount = <String, int>{};
  _CompactionRun? _run;
  int _compactedSerial = 0;
  bool _polling = false;
  bool _disposed = false;

  bool get running => _run != null && _run!.sessionId == _session()?.id;

  /// 每次压缩成功落盘后递增，供外部监听（如增量提炼会话角色形象）。
  int get compactedSerial => _compactedSerial;

  /// 记录最近一次真实请求装配后的上下文占用，由主生成流程在装配完成后上报。
  void recordUsage({
    required String sessionId,
    required int estimatedTokens,
    required int? promptTokens,
    required int droppedHistoryMessages,
  }) {
    if (_disposed) return;
    if (ChatCompaction.shouldTrigger(
      estimatedTokens: estimatedTokens,
      promptTokens: promptTokens,
      droppedHistoryMessages: droppedHistoryMessages,
    )) {
      _pendingSignals[sessionId] = (
        sessionId: sessionId,
        estimatedTokens: estimatedTokens,
        promptTokens: promptTokens,
        droppedHistoryMessages: droppedHistoryMessages,
      );
      schedule();
    } else {
      _pendingSignals.remove(sessionId);
    }
  }

  void schedule() {
    if (_polling || _disposed) return;
    _polling = true;
    scheduleMicrotask(() {
      _polling = false;
      _poll();
    });
  }

  void cancel() {
    final run = _run;
    if (run == null) return;
    _run = null;
    run.cancel();
    _notify();
  }

  Future<void> cancelAndWait() async {
    final run = _run;
    if (run == null) return;
    _run = null;
    run.cancel();
    try {
      await run.done;
    } catch (_) {}
    _notify();
  }

  void _poll() {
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

    // 若已覆盖回合被删改，先清空失效的压缩快照。
    if (session.compaction.isStaleFor(session.turns.map((t) => t.id))) {
      session.compaction = const ChatCompaction.empty();
      _attemptedAtTurnCount.remove(session.id);
      unawaited(_persist(session));
      return;
    }

    final signal = _pendingSignals[session.id];
    if (signal == null) return;

    final completed = [
      for (final turn in session.turns)
        if (turn.status == ChatTurnStatus.complete && _turnHasContent(turn))
          turn,
    ];
    final turnCount = completed.length;
    // 防循环：本轮数已尝试过压缩，或总回合数不足以留出最近原文窗口，则跳过。
    if (turnCount <= ChatCompaction.keepRecentTurns ||
        _attemptedAtTurnCount[session.id] == turnCount) {
      return;
    }

    final foldable = completed.sublist(
      0,
      completed.length - ChatCompaction.keepRecentTurns,
    );
    final existing = session.compaction;
    final coveredSet = existing.coveredTurnIds.toSet();
    final newlyFolded = [
      for (final turn in foldable)
        if (!coveredSet.contains(turn.id)) turn,
    ];
    if (newlyFolded.isEmpty) {
      _pendingSignals.remove(session.id);
      return;
    }

    _attemptedAtTurnCount[session.id] = turnCount;
    final run = _CompactionRun(session.id);
    _run = run;
    _notify();
    unawaited(
      _execute(
        run: run,
        session: session,
        token: token,
        existingSummary: existing.summary,
        newlyFolded: newlyFolded,
        allCoveredIds: [for (final turn in foldable) turn.id],
        lastTokenCount: signal.estimatedTokens,
      ),
    );
  }

  Future<void> _execute({
    required _CompactionRun run,
    required ChatSession session,
    required ChatSessionSettingsToken token,
    required String existingSummary,
    required List<ChatTurn> newlyFolded,
    required List<String> allCoveredIds,
    required int lastTokenCount,
  }) async {
    bool current() =>
        !_disposed &&
        !run.cancelled &&
        identical(_run, run) &&
        _isSettingsCurrent(token);
    try {
      final configuration = await _connections.loadConfiguration();
      if (!current()) return;
      final target = _resolveTarget(configuration, session.modelTarget);
      final allocation = ChatRouteAllocation.prepare(
        configuration: configuration.select(target),
        cursors: session.routingCursors,
        tokenizerProvider: _tokenizerProvider,
      );
      if (allocation == null) return;

      final presetContext = await _presetContextTokens(session);
      if (!current()) return;
      final contextTokens = presetContext ?? configuration.contextTokens;
      final replyTokens = contextTokens == null
          ? _defaultReplyTokens
          : math.min(_defaultReplyTokens, math.max(512, contextTokens ~/ 6));

      final prompt = _buildCompactionMessages(
        existingSummary: existingSummary,
        newlyFolded: newlyFolded,
      );
      final service = ChatGenerationService(_generation);
      run.onCancel = service.dispose;
      try {
        final operation = service.start(
          targetTurnId: 'context-compaction',
          plan: allocation.plan,
          messages: prompt,
          sampling: SamplingParameters(maxTokens: replyTokens),
          isCurrent: current,
          onAttempts: (_) {},
        );
        final result = await runWithUsagePurpose(
          UsagePurpose.summary,
          () => operation.result,
        );
        if (!current()) return;
        final text = result.text?.trim() ?? '';
        if (result.kind != ChatGenerationResultKind.completed || text.isEmpty) {
          return;
        }
        final clipped = text.length > ChatCompaction.maxSummaryChars
            ? text.substring(0, ChatCompaction.maxSummaryChars)
            : text;
        session.compaction = ChatCompaction(
          summary: clipped,
          coveredTurnIds: List<String>.unmodifiable(allCoveredIds),
          lastTokenCount: lastTokenCount,
        );
        _pendingSignals.remove(session.id);
        final saved = await _persist(session);
        if (saved) {
          await _archiveCompactionMemory(session.id, clipped);
          _compactedSerial++;
        }
      } finally {
        service.dispose();
      }
    } on ChatFailure {
      // 压缩失败静默跳过，下一次新增回合后再尝试，不阻塞正常聊天。
    } catch (_) {
      // 静默兜底。
    } finally {
      run.complete();
      if (identical(_run, run)) _run = null;
      _notify();
      schedule();
    }
  }

  Future<void> _archiveCompactionMemory(
    String sessionId,
    String summaryText,
  ) async {
    final memory = _memory;
    if (memory == null || summaryText.trim().isEmpty) return;
    try {
      final settings = await memory.loadSettings();
      if (!settings.longTermEnabled) return;
      final existing = await memory.loadEntries(sessionId);
      final entry = MemoryEntry(
        id: newOpaqueId(),
        content: summaryText.trim(),
        createdAt: DateTime.now(),
      );
      await memory.saveEntries(sessionId, [...existing, entry]);
    } catch (_) {
      // 长期记忆写入失败不影响压缩主流程。
    }
  }

  ModelTarget? _resolveTarget(
    ModelConfiguration configuration,
    ModelTarget? sessionTarget,
  ) {
    final assigned = configuration.purposeTargets[ModelUsagePurpose.summary];
    if (assigned != null && configuration.contains(assigned)) return assigned;
    return sessionTarget ?? configuration.currentTarget;
  }

  Future<int?> _presetContextTokens(ChatSession session) async {
    final id = session.resources.presetId;
    if (id == null) return null;
    final catalog = await _resources?.load();
    if (catalog == null) return null;
    for (final preset in catalog.presets) {
      if (preset.id == id) return preset.contextTokens;
    }
    return null;
  }

  static List<ChatMessage> _buildCompactionMessages({
    required String existingSummary,
    required List<ChatTurn> newlyFolded,
  }) {
    final buffer = StringBuffer();
    if (existingSummary.trim().isNotEmpty) {
      buffer.writeln('【已有早期剧情摘要】');
      buffer.writeln(existingSummary.trim());
      buffer.writeln();
    }
    buffer.writeln('【需要并入摘要的新增早期对话】');
    for (final turn in newlyFolded) {
      if (turn.userVisibility.includedInHistory &&
          turn.userText.trim().isNotEmpty) {
        buffer.writeln('用户：${turn.userText.trim()}');
      }
      if (turn.assistantVisibility.includedInHistory &&
          turn.assistantText.trim().isNotEmpty) {
        buffer.writeln('角色：${turn.assistantText.trim()}');
      }
    }
    return [
      const ChatMessage(
        role: ChatMessageRole.system,
        content:
            '你是一个角色扮演对话上下文压缩助手。请将给定的已有摘要与新增早期对话合并为一份紧凑、连贯的滚动剧情摘要，用于后续对话衔接。\n'
            '要求：\n'
            '1. 保留关键剧情进展、人物关系变化、重要约定/伏笔、当前状态与位置、关键物品或设定。\n'
            '2. 去除寒暄、重复描写和无关细节，语言精炼客观。\n'
            '3. 只输出压缩后的摘要正文，不要添加标题前缀或多余解释。',
      ),
      ChatMessage(role: ChatMessageRole.user, content: buffer.toString()),
    ];
  }

  static bool _turnHasContent(ChatTurn turn) =>
      (turn.userVisibility.includedInHistory &&
          turn.userText.trim().isNotEmpty) ||
      (turn.assistantVisibility.includedInHistory &&
          turn.assistantText.trim().isNotEmpty);

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    cancel();
    super.dispose();
  }
}

final class _CompactionRun {
  _CompactionRun(this.sessionId);

  final String sessionId;
  final _completer = Completer<void>();
  bool cancelled = false;
  VoidCallback? onCancel;

  Future<void> get done => _completer.future;

  void cancel() {
    cancelled = true;
    onCancel?.call();
  }

  void complete() {
    if (!_completer.isCompleted) _completer.complete();
  }
}
