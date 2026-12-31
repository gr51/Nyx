// 分卷摘要与主动召回服务：解析模型的分卷/关键词召回指令，并按相关性从原始回合提取精确正文片段。
import '../models/chat_compaction.dart';
import '../models/chat_turn.dart';

final class StoryVolumeRecallQuery {
  const StoryVolumeRecallQuery({
    this.volumeNumbers = const {},
    this.keywords = const [],
  });

  final Set<int> volumeNumbers;
  final List<String> keywords;

  bool get isEmpty => volumeNumbers.isEmpty && keywords.isEmpty;
}

abstract final class StoryVolumeRecallService {
  static final _recallDirectivePattern = RegExp(
    r'\[\[recall:([^\]]+)\]\]',
    caseSensitive: false,
  );

  /// 从文本中解析模型发出的 `[[recall:vol=2]]` / `[[recall:query=关键词]]` 指令。
  static StoryVolumeRecallQuery parseDirectives(String text) {
    if (text.isEmpty) return const StoryVolumeRecallQuery();
    final volumes = <int>{};
    final keywords = <String>[];
    for (final match in _recallDirectivePattern.allMatches(text)) {
      final body = match.group(1)?.trim() ?? '';
      if (body.isEmpty) continue;
      for (final part in body.split(RegExp(r'[,;]'))) {
        final trimmed = part.trim();
        if (trimmed.isEmpty) continue;
        final kv = trimmed.split('=');
        if (kv.length != 2) continue;
        final key = kv[0].trim().toLowerCase();
        final value = kv[1].trim();
        if (value.isEmpty) continue;
        if (key == 'vol' || key == 'volume') {
          final parsed = int.tryParse(value);
          if (parsed != null && parsed > 0) volumes.add(parsed);
        } else if (key == 'query' || key == 'q' || key == 'keyword') {
          keywords.add(value);
        }
      }
    }
    return StoryVolumeRecallQuery(
      volumeNumbers: Set.unmodifiable(volumes),
      keywords: List.unmodifiable(keywords),
    );
  }

  /// 清理正文里的召回控制指令，不泄露到气泡显示中。
  static String stripDirectives(String text) =>
      text.replaceAll(_recallDirectivePattern, '').trim();

  /// 从一段摘要文本提炼用于索引的关键词列表（去重，最多 12 个）。
  static List<String> extractKeywords(String summary) {
    final tokens = <String>{};
    final matches = RegExp(
      r'[\u4e00-\u9fa5]{2,8}|[A-Za-z][A-Za-z0-9_-]{2,20}',
    ).allMatches(summary);
    const stopWords = {
      '主角', '玩家', '对话', '剧情', '当前', '已经', '继续', '随后', '之后',
      '然后', '因为', '所以', '但是', '如果', '这个', '那个', '他们', '她们',
    };
    for (final match in matches) {
      final token = match.group(0)!.trim();
      if (stopWords.contains(token)) continue;
      tokens.add(token);
      if (tokens.length >= 12) break;
    }
    return List<String>.unmodifiable(tokens);
  }

  /// 结合最新用户输入、上一条助手回复中的主动召回指令以及分卷索引，构建「分卷目录 + 主动召回原文」提示段。
  static String buildCompactionContext({
    required ChatCompaction compaction,
    required List<ChatTurn> allTurns,
    String recentQueryText = '',
    int maxRecalledTurns = 4,
    int maxRecallChars = 3200,
  }) {
    final buffer = StringBuffer();
    if (compaction.volumes.isEmpty) {
      buffer.writeln('[早期剧情摘要（已自动压缩，以下为较早对话的滚动总结）]');
      buffer.write(compaction.summary.trim());
      return buffer.toString();
    }

    buffer.writeln('[早期剧情分卷档案（不可变分卷，近期回合保留完整原文）]');
    for (final volume in compaction.volumes) {
      final titlePart = volume.title.trim().isEmpty
          ? '第 ${volume.volumeNumber} 卷'
          : '第 ${volume.volumeNumber} 卷 · ${volume.title.trim()}';
      buffer.writeln('【$titlePart】（${volume.turnIds.length} 回合）');
      buffer.writeln(volume.summary.trim());
    }
    buffer.writeln(
      '如需查阅某卷原始正文细节，可在回复末尾附带 [[recall:vol=卷号]] 或 [[recall:query=关键词]]，系统将在下回合自动调出对应原文。',
    );

    final parsed = parseDirectives(recentQueryText);
    final selectedTurnIds = <String>{};
    final turnById = <String, ChatTurn>{
      for (final turn in allTurns)
        if (turn.status == ChatTurnStatus.complete) turn.id: turn,
    };

    for (final volNum in parsed.volumeNumbers) {
      for (final volume in compaction.volumes) {
        if (volume.volumeNumber == volNum) {
          selectedTurnIds.addAll(volume.turnIds.take(maxRecalledTurns));
        }
      }
    }

    final queryTerms = <String>[
      ...parsed.keywords,
      ...extractKeywords(recentQueryText).take(6),
    ];
    if (selectedTurnIds.length < maxRecalledTurns && queryTerms.isNotEmpty) {
      final scored = <({String turnId, int score})>[];
      for (final volume in compaction.volumes) {
        for (final turnId in volume.turnIds) {
          if (selectedTurnIds.contains(turnId)) continue;
          final turn = turnById[turnId];
          if (turn == null) continue;
          final haystack = '${turn.userText} ${turn.assistantText}';
          var score = 0;
          for (final term in queryTerms) {
            if (term.length >= 2 && haystack.contains(term)) {
              score += term.length;
            }
          }
          if (score > 0) scored.add((turnId: turnId, score: score));
        }
      }
      scored.sort((a, b) => b.score.compareTo(a.score));
      for (final hit in scored) {
        if (selectedTurnIds.length >= maxRecalledTurns) break;
        selectedTurnIds.add(hit.turnId);
      }
    }

    if (selectedTurnIds.isNotEmpty) {
      final excerpts = <String>[];
      var usedChars = 0;
      for (final turn in allTurns) {
        if (!selectedTurnIds.contains(turn.id)) continue;
        final snippet = StringBuffer();
        if (turn.userText.trim().isNotEmpty) {
          snippet.writeln('用户：${_clip(turn.userText.trim(), 360)}');
        }
        if (turn.assistantText.trim().isNotEmpty) {
          snippet.writeln('角色：${_clip(turn.assistantText.trim(), 520)}');
        }
        final text = snippet.toString().trim();
        if (text.isEmpty) continue;
        if (usedChars + text.length > maxRecallChars && excerpts.isNotEmpty) {
          break;
        }
        excerpts.add(text);
        usedChars += text.length;
      }
      if (excerpts.isNotEmpty) {
        buffer.writeln('');
        buffer.writeln('[主动召回的早期原文片段]');
        for (var i = 0; i < excerpts.length; i++) {
          if (i > 0) buffer.writeln('---');
          buffer.writeln(excerpts[i]);
        }
      }
    }

    return buffer.toString().trimRight();
  }

  static String _clip(String text, int maxChars) {
    if (text.length <= maxChars) return text;
    return '${text.substring(0, maxChars)}…';
  }
}
