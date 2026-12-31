// 后台自动压缩调度器：在上下文占用达到阈值或触发超限时，将早期完整回合分批滚动压缩为单条摘要，不污染长期记忆。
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
import '../../domain/models/chat_resource_selection.dart';
import '../../domain/models/chat_session.dart';
import '../../domain/models/chat_turn.dart';
import '../../domain/repositories/chat_generation_repository.dart';
import '../../domain/services/chat_generation_service.dart';
import '../../domain/services/chat_route_allocation.dart';
import '../../domain/services/chat_usage_purpose.dart';
import '../../domain/services/chat_worldbook_tokenizer_provider.dart';
import '../../domain/services/model_context_window.dart';
import '../../domain/services/story_volume_recall.dart';
import '../view_models/chat_session_settings_token.dart';

typedef ChatCompactionSignal = ({
  String sessionId,
  int estimatedTokens,
  int? promptTokens,
  int droppedHistoryMessages,
  bool force,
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
  final _attemptedAtSignature =
      <String, ({int turnCount, int coveredCount, bool forced})>{};
  final _reportedContextLimits = <String, int>{};
  _CompactionRun? _run;
  int _compactedSerial = 0;
  bool _polling = false;
  bool _disposed = false;

  bool get running => _run != null && _run!.sessionId == _session()?.id;

  /// 每次压缩成功落盘后递增，供外部监听（如增量提炼会话角色形象）。
  int get compactedSerial => _compactedSerial;

  /// 为未显式设置上下文上限的会话提供自动压缩软上限：优先采用服务商报错的真实上限，其次按模型名推断，最后保守兜底。
  int softContextLimitFor(String sessionId, {String? modelId}) {
    final reported = _reportedContextLimits[sessionId];
    final inferred = inferModelContextTokens(modelId);
    if (reported != null && inferred != null) {
      return math.min(reported, inferred);
    }
    return reported ?? inferred ?? defaultAutoCompactionContextTokens;
  }

  /// 记录最近一次真实请求装配后的上下文占用，由主生成流程在装配完成后上报。
  void recordUsage({
    required String sessionId,
    required int estimatedTokens,
    required int? promptTokens,
    required int droppedHistoryMessages,
    String? modelId,
  }) {
    if (_disposed) return;
    final effectivePromptTokens =
        promptTokens ??
        math.max(
          1024,
          softContextLimitFor(sessionId, modelId: modelId) - _defaultReplyTokens,
        );
    if (ChatCompaction.shouldTrigger(
      estimatedTokens: estimatedTokens,
      promptTokens: effectivePromptTokens,
      droppedHistoryMessages: droppedHistoryMessages,
    )) {
      final previous = _pendingSignals[sessionId];
      _pendingSignals[sessionId] = (
        sessionId: sessionId,
        estimatedTokens: estimatedTokens,
        promptTokens: effectivePromptTokens,
        droppedHistoryMessages: droppedHistoryMessages,
        force: previous?.force ?? false,
      );
      schedule();
    } else if (_pendingSignals[sessionId]?.force != true) {
      _pendingSignals.remove(sessionId);
    }
  }

  /// 本地预算超限或服务商返回上下文超限时，记录上限并立即触发强制压缩。
  void recordOverflow({
    required String sessionId,
    int? estimatedTokens,
    int? reportedContextLimit,
  }) {
    if (_disposed) return;
    if (reportedContextLimit != null && reportedContextLimit > 0) {
      final previous = _reportedContextLimits[sessionId];
      _reportedContextLimits[sessionId] = previous == null
          ? reportedContextLimit
          : math.min(previous, reportedContextLimit);
    }
    _attemptedAtSignature.remove(sessionId);
    final previous = _pendingSignals[sessionId];
    _pendingSignals[sessionId] = (
      sessionId: sessionId,
      estimatedTokens: estimatedTokens ?? previous?.estimatedTokens ?? 0,
      promptTokens: reportedContextLimit ?? previous?.promptTokens,
      droppedHistoryMessages: previous?.droppedHistoryMessages ?? 1,
      force: true,
    );
    schedule();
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
      final liveTurnIds = session.turns.map((t) => t.id).toSet();
      final retainedVolumes = [
        for (final volume in session.compaction.volumes)
          if (volume.turnIds.every(liveTurnIds.contains)) volume,
      ];
      session.compaction = ChatCompaction(volumes: retainedVolumes);
      _attemptedAtSignature.remove(session.id);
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
    final forced = signal.force;
    final keepRecent = forced
        ? (turnCount > ChatCompaction.overflowKeepRecentTurns
              ? ChatCompaction.overflowKeepRecentTurns
              : (turnCount > 1 ? 1 : 0))
        : ChatCompaction.keepRecentTurns;

    final existing = session.compaction;
    final coveredCount = existing.coveredTurnIds.length;
    // 防循环：同轮数、同覆盖进度、同模式下已尝试过压缩，或总回合数不足以留出原文窗口，则跳过。
    final lastAttempt = _attemptedAtSignature[session.id];
    if (turnCount <= keepRecent ||
        (lastAttempt != null &&
            lastAttempt.turnCount == turnCount &&
            lastAttempt.coveredCount == coveredCount &&
            (lastAttempt.forced || !forced))) {
      return;
    }

    final foldable = completed.sublist(0, completed.length - keepRecent);
    final coveredSet = existing.coveredTurnIds.toSet();
    final newlyFolded = [
      for (final turn in foldable)
        if (!coveredSet.contains(turn.id)) turn,
    ];
    if (newlyFolded.isEmpty) {
      _pendingSignals.remove(session.id);
      return;
    }

    _attemptedAtSignature[session.id] = (
      turnCount: turnCount,
      coveredCount: coveredCount,
      forced: forced,
    );
    final run = _CompactionRun(session.id);
    _run = run;
    _notify();
    unawaited(
      _execute(
        run: run,
        session: session,
        token: token,
        existingSummary: existing.summary,
        alreadyCoveredIds: existing.coveredTurnIds,
        newlyFolded: newlyFolded,
        lastTokenCount: signal.estimatedTokens,
      ),
    );
  }

  Future<void> _execute({
    required _CompactionRun run,
    required ChatSession session,
    required ChatSessionSettingsToken token,
    required String existingSummary,
    required List<String> alreadyCoveredIds,
    required List<ChatTurn> newlyFolded,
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
      final candidate = allocation.plan.candidates.firstOrNull;
      final candidateModelId = candidate?.connection.modelId;
      final explicitContext =
          presetContext ??
          candidate?.connection.contextTokens ??
          configuration.contextTokens;
      final softContext = softContextLimitFor(
        session.id,
        modelId: candidateModelId,
      );
      final effectiveContext = explicitContext == null
          ? softContext
          : math.min(explicitContext, softContext);
      final replyTokens = math.min(
        math.max(_defaultReplyTokens, 2048),
        math.max(512, effectiveContext ~/ 6),
      );
      // 单次压缩批次上限，避免待压缩历史本身撑爆压缩模型上下文（如 256k / 128k）。
      final batchTokenBudget = math.max(
        6000,
        math.min((effectiveContext * 0.45).round(), 48000),
      );
      final batches = _partitionTurnsForCompaction(
        newlyFolded,
        maxBatchTokens: batchTokenBudget,
      );

      var rollingSummary = existingSummary;
      final coveredIds = <String>[...alreadyCoveredIds];
      final volumes = <StoryVolume>[...session.compaction.volumes];
      var persistedAny = false;
      var completedAllBatches = false;

      final service = ChatGenerationService(_generation);
      run.onCancel = service.dispose;
      try {
        var allBatchesSucceeded = true;
        for (final batch in batches) {
          if (!current()) return;
          final prompt = _buildCompactionMessages(
            existingSummary: rollingSummary,
            newlyFolded: batch,
            maxTurnChars: math.max(4000, batchTokenBudget * 2),
          );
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
          if (result.kind != ChatGenerationResultKind.completed ||
              text.isEmpty) {
            allBatchesSucceeded = false;
            break;
          }
          final previousCompaction = session.compaction;
          final nextSummary = _safePrefix(text, ChatCompaction.maxSummaryChars);
          final batchTurnIds = List<String>.unmodifiable(
            batch.map((turn) => turn.id),
          );
          final nextCoveredIds = List<String>.unmodifiable([
            ...coveredIds,
            ...batchTurnIds,
          ]);
          final volumeNumber = volumes.length + 1;
          final volumeSummary = _safePrefix(text, 4000);
          final newVolume = StoryVolume(
            volumeNumber: volumeNumber,
            title: _deriveVolumeTitle(volumeSummary, volumeNumber),
            summary: volumeSummary,
            turnIds: batchTurnIds,
            keywords: StoryVolumeRecallService.extractKeywords(volumeSummary),
            createdAtIso: DateTime.now().toUtc().toIso8601String(),
          );
          final nextVolumes = List<StoryVolume>.unmodifiable([
            ...volumes,
            newVolume,
          ]);
          session.compaction = ChatCompaction(
            summary: nextSummary,
            coveredTurnIds: nextCoveredIds,
            lastTokenCount: lastTokenCount,
            volumes: nextVolumes,
          );
          var saved = false;
          try {
            saved = await _persist(session);
          } finally {
            if (!saved &&
                identical(session.compaction.coveredTurnIds, nextCoveredIds)) {
              // 落盘失败或抛出异常时回滚内存快照，避免未持久化摘要被当作已覆盖参与后续请求。
              session.compaction = previousCompaction;
            }
          }
          if (!saved) {
            allBatchesSucceeded = false;
            break;
          }
          rollingSummary = nextSummary;
          coveredIds
            ..clear()
            ..addAll(nextCoveredIds);
          volumes
            ..clear()
            ..addAll(nextVolumes);
          persistedAny = true;
          if (!current()) return;
        }
        completedAllBatches = allBatchesSucceeded;
        if (persistedAny) {
          if (completedAllBatches) {
            _pendingSignals.remove(session.id);
          }
          await _archiveCompactionMemory(session.id, rollingSummary);
          _compactedSerial++;
        }
      } finally {
        service.dispose();
        // 无论正常中断、保存失败还是后续批次抛异常，若本轮已部分落盘，统一把尝试签名推进到最新覆盖进度，
        // 防止 finally 中 schedule() 因 coveredCount 变化而立即自旋重试。
        if (persistedAny && !completedAllBatches) {
          final previous = _attemptedAtSignature[session.id];
          if (previous != null) {
            _attemptedAtSignature[session.id] = (
              turnCount: previous.turnCount,
              coveredCount: coveredIds.length,
              forced: previous.forced,
            );
          }
        }
      }
    } on ChatFailure {
      // 压缩失败静默跳过，下一次新增回合或再次超限时重试，不阻塞正常聊天。
    } catch (_) {
      // 静默兜底。
    } finally {
      run.complete();
      if (identical(_run, run)) _run = null;
      _notify();
      schedule();
    }
  }

  /// 按保守词元估算把待压缩回合切分为若干安全批次，避免单次压缩请求自身超出上下文窗口。
  static List<List<ChatTurn>> _partitionTurnsForCompaction(
    List<ChatTurn> turns, {
    required int maxBatchTokens,
  }) {
    final batches = <List<ChatTurn>>[];
    var currentBatch = <ChatTurn>[];
    var currentTokens = 0;
    for (final turn in turns) {
      final turnTokens = _estimateTurnTokens(turn);
      if (currentBatch.isNotEmpty &&
          currentTokens + turnTokens > maxBatchTokens) {
        batches.add(currentBatch);
        currentBatch = <ChatTurn>[];
        currentTokens = 0;
      }
      currentBatch.add(turn);
      currentTokens += turnTokens;
    }
    if (currentBatch.isNotEmpty) {
      batches.add(currentBatch);
    }
    return batches;
  }

  static int _estimateTurnTokens(ChatTurn turn) {
    var chars = 0;
    if (turn.userVisibility.includedInHistory) {
      chars += turn.userText.length;
    }
    if (turn.assistantVisibility.includedInHistory) {
      chars += turn.assistantText.length;
    }
    // 中文场景保守按 ~1.5 字符 / token 估算，宁可多拆批不让压缩请求超限。
    return (chars * 2 ~/ 3) + 32;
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
    final selection = session.resources;
    if (selection.presetMode == ChatPresetMode.none) return null;
    final catalog = await _resources?.load();
    if (catalog == null) return null;
    final targetId = selection.presetMode == ChatPresetMode.selected
        ? selection.presetId
        : catalog.defaultPresetId;
    if (targetId == null) return null;
    for (final preset in catalog.presets) {
      if (preset.id == targetId) return preset.contextTokens;
    }
    return null;
  }

  static String _safePrefix(String value, int maxCodeUnits) {
    if (value.length <= maxCodeUnits) return value;
    var end = maxCodeUnits;
    if (end > 0) {
      final last = value.codeUnitAt(end - 1);
      if (last >= 0xD800 && last <= 0xDBFF) {
        end--;
      }
    }
    return value.substring(0, end);
  }

  static String _safeSuffix(String value, int maxCodeUnits) {
    if (value.length <= maxCodeUnits) return value;
    var start = value.length - maxCodeUnits;
    if (start < value.length) {
      final first = value.codeUnitAt(start);
      if (first >= 0xDC00 && first <= 0xDFFF) {
        start++;
      }
    }
    return value.substring(start);
  }

  static String _clipForCompaction(String value, int limit) {
    final trimmed = value.trim();
    if (trimmed.length <= limit) return trimmed;
    final half = limit ~/ 2;
    return '${_safePrefix(trimmed, half)}\n…（中间过长已省略）…\n${_safeSuffix(trimmed, half)}';
  }

  static List<ChatMessage> _buildCompactionMessages({
    required String existingSummary,
    required List<ChatTurn> newlyFolded,
    int maxTurnChars = 64000,
  }) {
    final buffer = StringBuffer();
    if (existingSummary.trim().isNotEmpty) {
      buffer.writeln('【已有早期剧情摘要】');
      buffer.writeln(existingSummary.trim());
      buffer.writeln();
    }
    buffer.writeln('【需要并入摘要的新增早期对话】');
    final perSideLimit = math.max(2000, maxTurnChars ~/ 2);
    for (final turn in newlyFolded) {
      if (turn.userVisibility.includedInHistory &&
          turn.userText.trim().isNotEmpty) {
        buffer.writeln('用户：${_clipForCompaction(turn.userText, perSideLimit)}');
      }
      if (turn.assistantVisibility.includedInHistory &&
          turn.assistantText.trim().isNotEmpty) {
        buffer.writeln(
          '角色：${_clipForCompaction(turn.assistantText, perSideLimit)}',
        );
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

  static String _deriveVolumeTitle(String summary, int volumeNumber) {
    final lines = summary.split(RegExp(r'[\u000A\u000D。！？.!?]'));
    final firstLine = lines
        .map((part) => part.trim())
        .firstWhere((part) => part.isNotEmpty, orElse: () => '');
    if (firstLine.isEmpty) return '第 $volumeNumber 卷';
    return firstLine.length <= 24 ? firstLine : '${firstLine.substring(0, 24)}…';
  }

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
