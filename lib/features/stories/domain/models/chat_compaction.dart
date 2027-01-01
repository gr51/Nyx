// 描述会话级上下文自动压缩状态：已折叠的早期回合、分卷摘要与防循环水位。
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'chat_turn.dart';

/// 不可变剧情分卷：将较早连续回合封存为只读卷目，支持按卷号与关键词主动召回原文。
final class StoryVolume {
  const StoryVolume({
    required this.volumeNumber,
    required this.title,
    required this.summary,
    required this.turnIds,
    this.keywords = const [],
    this.createdAtIso = '',
    this.sourceDigest = '',
  });

  final int volumeNumber;
  final String title;
  final String summary;
  final List<String> turnIds;
  final List<String> keywords;
  final String createdAtIso;
  final String sourceDigest;

  static final _digests = Expando<({List<ChatTurn> turns, String digest})>();

  static String digestTurns(Iterable<ChatTurn> turns) {
    final batch = List<ChatTurn>.unmodifiable(turns);
    final cached = batch.isEmpty ? null : _digests[batch.first];
    if (cached != null && cached.turns.length == batch.length) {
      var index = 0;
      while (index < batch.length && identical(batch[index], cached.turns[index])) {
        index++;
      }
      if (index == batch.length) return cached.digest;
    }
    final source = [
      for (final turn in batch)
        [
          turn.id,
          turn.status.name,
          turn.userVisibility.name,
          if (turn.userVisibility.includedInHistory) turn.userText else null,
          turn.assistantVisibility.name,
          if (turn.assistantVisibility.includedInHistory)
            turn.assistantCandidateIdAt(turn.selectedReply)
          else
            null,
          if (turn.assistantVisibility.includedInHistory)
            turn.assistantText
          else
            null,
        ],
    ];
    final digest = sha256.convert(utf8.encode(jsonEncode(source))).toString();
    if (batch.isNotEmpty) _digests[batch.first] = (turns: batch, digest: digest);
    return digest;
  }

  bool get isValid =>
      volumeNumber > 0 &&
      summary.trim().isNotEmpty &&
      turnIds.isNotEmpty &&
      turnIds.every((id) => id.isNotEmpty) &&
      (sourceDigest.isEmpty || RegExp(r'^[a-f0-9]{64}$').hasMatch(sourceDigest));

  Map<String, Object?> toJson() => {
    'volumeNumber': volumeNumber,
    'title': title,
    'summary': summary,
    'turnIds': turnIds,
    if (keywords.isNotEmpty) 'keywords': keywords,
    if (createdAtIso.isNotEmpty) 'createdAtIso': createdAtIso,
    if (sourceDigest.isNotEmpty) 'sourceDigest': sourceDigest,
  };

  factory StoryVolume.fromJson(Map<String, Object?> json) => StoryVolume(
    volumeNumber: (json['volumeNumber'] as num?)?.toInt() ?? 0,
    title: (json['title'] as String?) ?? '',
    summary: (json['summary'] as String?) ?? '',
    turnIds: List<String>.unmodifiable([
      for (final item in (json['turnIds'] as List? ?? const []))
        if (item is String && item.isNotEmpty) item,
    ]),
    keywords: List<String>.unmodifiable([
      for (final item in (json['keywords'] as List? ?? const []))
        if (item is String && item.trim().isNotEmpty) item.trim(),
    ]),
    createdAtIso: (json['createdAtIso'] as String?) ?? '',
    sourceDigest: (json['sourceDigest'] as String?) ?? '',
  );

  @override
  bool operator ==(Object other) {
    if (other is! StoryVolume) return false;
    if (other.volumeNumber != volumeNumber ||
        other.title != title ||
        other.summary != summary ||
        other.createdAtIso != createdAtIso ||
        other.sourceDigest != sourceDigest ||
        other.turnIds.length != turnIds.length ||
        other.keywords.length != keywords.length) {
      return false;
    }
    for (var i = 0; i < turnIds.length; i++) {
      if (other.turnIds[i] != turnIds[i]) return false;
    }
    for (var i = 0; i < keywords.length; i++) {
      if (other.keywords[i] != keywords[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
    volumeNumber,
    title,
    summary,
    Object.hashAll(turnIds),
    Object.hashAll(keywords),
    createdAtIso,
    sourceDigest,
  );
}

final class ChatCompaction {
  const ChatCompaction({
    this.summary = '',
    this.coveredTurnIds = const [],
    this.lastTokenCount,
    this.volumes = const [],
  });

  const ChatCompaction.empty()
    : summary = '',
      coveredTurnIds = const [],
      lastTokenCount = null,
      volumes = const [];

  /// 上下文占用率达到此比例时自动触发压缩。
  static const triggerRatio = 0.85;

  /// 常规压缩时默认保留最近若干完整回合的原文，确保衔接不断层。
  static const keepRecentTurns = 6;

  /// 发生上下文超限时允许进一步收紧保留窗口，确保长对话可立即自救。
  static const overflowKeepRecentTurns = 2;

  /// 摘要正文最大字符数，避免压缩结果本身反向撑爆上下文。
  static const maxSummaryChars = 24000;

  /// 单次最多记录的已覆盖回合数。
  static const maxCoveredTurns = 10000;

  final String summary;
  final List<String> coveredTurnIds;
  final int? lastTokenCount;
  final List<StoryVolume> volumes;

  bool get isEmpty => summary.trim().isEmpty || coveredTurnIds.isEmpty;

  bool get isValid =>
      summary.length <= maxSummaryChars &&
      coveredTurnIds.length <= maxCoveredTurns &&
      coveredTurnIds.every((id) => id.isNotEmpty) &&
      (lastTokenCount == null || lastTokenCount! >= 0) &&
      volumes.every((v) => v.isValid) &&
      (isEmpty || (summary.trim().isNotEmpty && coveredTurnIds.isNotEmpty));

  /// 若已覆盖的回合被删除（不再存在于当前会话回合列表中），则压缩摘要失效。
  bool isStaleFor(Iterable<String> liveTurnIds) {
    if (isEmpty) return false;
    final live = liveTurnIds.toSet();
    return coveredTurnIds.any((id) => !live.contains(id));
  }

  ChatCompaction validatedFor(List<ChatTurn> turns) {
    if (isEmpty || volumes.isEmpty) return const ChatCompaction.empty();
    final eligible = turns.where(canCompact).iterator;
    var validVolumeCount = 0;
    var validTurnCount = 0;
    for (final volume in volumes) {
      if (!volume.isValid ||
          volume.sourceDigest.isEmpty ||
          volume.volumeNumber != validVolumeCount + 1 ||
          validTurnCount + volume.turnIds.length > coveredTurnIds.length) {
        break;
      }
      final sourceTurns = <ChatTurn>[];
      for (final turnId in volume.turnIds) {
        if (!eligible.moveNext() ||
            eligible.current.id != turnId ||
            coveredTurnIds[validTurnCount + sourceTurns.length] != turnId) {
          break;
        }
        sourceTurns.add(eligible.current);
      }
      if (sourceTurns.length != volume.turnIds.length ||
          StoryVolume.digestTurns(sourceTurns) != volume.sourceDigest) {
        break;
      }
      validVolumeCount++;
      validTurnCount += sourceTurns.length;
    }
    if (validVolumeCount == 0) return const ChatCompaction.empty();
    if (validVolumeCount == volumes.length &&
        validTurnCount == coveredTurnIds.length) {
      return this;
    }
    final retained = List<StoryVolume>.unmodifiable(volumes.take(validVolumeCount));
    return ChatCompaction(
      summary: recentSummary(retained),
      coveredTurnIds: List.unmodifiable(coveredTurnIds.take(validTurnCount)),
      lastTokenCount: lastTokenCount,
      volumes: retained,
    );
  }

  static String recentSummary(List<StoryVolume> volumes) {
    final summaries = <String>[];
    var remaining = maxSummaryChars;
    for (final volume in volumes.reversed) {
      final text = volume.summary.trim();
      if (text.isEmpty) continue;
      if (text.length > remaining) {
        if (summaries.isEmpty) {
          final last = text.codeUnitAt(remaining - 1);
          if (last >= 0xD800 && last <= 0xDBFF) remaining--;
          return text.substring(0, remaining);
        }
        break;
      }
      summaries.add(text);
      remaining -= text.length + 2;
      if (remaining <= 0) break;
    }
    return summaries.reversed.join('\n\n');
  }

  static bool canCompact(ChatTurn turn) =>
      turn.status == ChatTurnStatus.complete &&
      ((turn.userVisibility.includedInHistory && turn.userText.trim().isNotEmpty) ||
          (turn.assistantVisibility.includedInHistory &&
              turn.assistantText.trim().isNotEmpty));

  /// 计算本次请求是否达到自动压缩阈值。
  static bool shouldTrigger({
    required int estimatedTokens,
    required int? promptTokens,
    required int droppedHistoryMessages,
    bool force = false,
  }) {
    if (force || droppedHistoryMessages > 0) return true;
    if (promptTokens == null || promptTokens <= 0) return false;
    final reserve = (promptTokens * 0.2).round().clamp(1024, 16384);
    final byRatio = (promptTokens * triggerRatio).round();
    final byReserve = promptTokens - reserve;
    final threshold = byRatio < byReserve ? byRatio : byReserve;
    return estimatedTokens >= threshold;
  }

  @override
  bool operator ==(Object other) {
    if (other is! ChatCompaction) return false;
    if (other.summary != summary ||
        other.lastTokenCount != lastTokenCount ||
        other.coveredTurnIds.length != coveredTurnIds.length ||
        other.volumes.length != volumes.length) {
      return false;
    }
    for (var i = 0; i < coveredTurnIds.length; i++) {
      if (other.coveredTurnIds[i] != coveredTurnIds[i]) return false;
    }
    for (var i = 0; i < volumes.length; i++) {
      if (other.volumes[i] != volumes[i]) return false;
    }
    return true;
  }

  @override
  int get hashCode =>
      Object.hash(
        summary,
        Object.hashAll(coveredTurnIds),
        lastTokenCount,
        Object.hashAll(volumes),
      );
}
