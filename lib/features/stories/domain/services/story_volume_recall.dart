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

  static const _maxDirectiveInputChars = 8192;
  static const _maxDirectiveValues = 8;
  static const _maxKeywordChars = 80;
  static const _maxDirectoryVolumes = 48;
  static const _maxDirectoryTitleChars = 100;
  static const _maxDirectorySummaryChars = 1200;
  static const _maxContextChars = 16000;
  static const _maxRecallTurns = 4;
  static const _maxRecallChars = 3200;
  static const _recallReserveChars = _maxRecallChars + 768;

  static StoryVolumeRecallQuery parseDirectives(String text) {
    if (text.isEmpty) return const StoryVolumeRecallQuery();
    final boundedText = text.length <= _maxDirectiveInputChars
        ? text
        : text.substring(text.length - _maxDirectiveInputChars);
    final volumes = <int>{};
    final keywords = <String>[];
    for (final match in _recallDirectivePattern.allMatches(boundedText)) {
      final body = match.group(1)?.trim() ?? '';
      if (body.isEmpty) continue;
      for (final part in body.split(RegExp(r'[,;]'))) {
        final trimmed = part.trim();
        if (trimmed.isEmpty) continue;
        final separator = trimmed.indexOf('=');
        if (separator < 1 || separator == trimmed.length - 1) continue;
        final key = trimmed.substring(0, separator).trim().toLowerCase();
        final value = trimmed.substring(separator + 1).trim();
        if (value.isEmpty) continue;
        if (key == 'vol' || key == 'volume') {
          final parsed = int.tryParse(value);
          if (parsed != null && parsed > 0) volumes.add(parsed);
        } else if (key == 'query' || key == 'q' || key == 'keyword') {
          final keyword = _clip(value, _maxKeywordChars).trim();
          if (keyword.isNotEmpty && !keywords.contains(keyword)) {
            keywords.add(keyword);
          }
        }
        if (volumes.length + keywords.length >= _maxDirectiveValues) break;
      }
      if (volumes.length + keywords.length >= _maxDirectiveValues) break;
    }
    return StoryVolumeRecallQuery(
      volumeNumbers: Set.unmodifiable(volumes),
      keywords: List.unmodifiable(keywords),
    );
  }

  static String stripDirectives(String text) =>
      text.replaceAll(_recallDirectivePattern, '').trim();

  static List<String> extractKeywords(String summary) {
    final boundedSummary = summary.length <= _maxDirectiveInputChars
        ? summary
        : summary.substring(0, _maxDirectiveInputChars);
    final tokens = <String>{};
    final matches = RegExp(
      r'[\u4e00-\u9fa5]{2,8}|[A-Za-z][A-Za-z0-9_-]{2,20}',
    ).allMatches(boundedSummary);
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

  static String buildCompactionContext({
    required ChatCompaction compaction,
    required List<ChatTurn> allTurns,
    String recentQueryText = '',
    int maxRecalledTurns = _maxRecallTurns,
    int maxRecallChars = _maxRecallChars,
  }) {
    final boundedMaxRecalledTurns = maxRecalledTurns.clamp(0, _maxRecallTurns);
    final boundedMaxRecallChars = maxRecallChars.clamp(0, _maxRecallChars);
    final validated = compaction.validatedFor(allTurns);
    if (validated.isEmpty) return '';
    final buffer = StringBuffer();
    var outputChars = 0;
    var outputLimit = _maxContextChars;

    void writeBounded(String value) {
      final available = outputLimit - outputChars;
      if (available <= 0 || value.isEmpty) return;
      final clipped = _clip(value, available);
      buffer.write(clipped);
      outputChars += clipped.length;
    }

    writeBounded('[早期剧情分卷档案（近期回合保留完整原文）]\n');
    outputLimit = _maxContextChars - _recallReserveChars;
    for (final volume in validated.volumes.reversed.take(_maxDirectoryVolumes)) {
      final title = _clip(volume.title.trim(), _maxDirectoryTitleChars);
      final titlePart = title.isEmpty
          ? '第${volume.volumeNumber}卷'
          : '第${volume.volumeNumber}卷 · $title';
      writeBounded('【$titlePart】（${volume.turnIds.length} 回合）\n');
      writeBounded('${_clip(volume.summary.trim(), _maxDirectorySummaryChars)}\n');
      if (outputChars >= outputLimit) break;
    }
    outputLimit = _maxContextChars;
    writeBounded(
      '需要查阅原文时，可在回复末尾附 [[recall:vol=卷号]] 或 [[recall:query=关键词]]，系统将在下回合调出对应原文。\n',
    );

    if (boundedMaxRecalledTurns == 0 ||
        boundedMaxRecallChars == 0 ||
        recentQueryText.isEmpty) {
      return buffer.toString().trimRight();
    }
    final parsed = parseDirectives(recentQueryText);
    final turnById = <String, ChatTurn>{
      for (final turn in allTurns)
        if (ChatCompaction.canCompact(turn)) turn.id: turn,
    };
    final selectedTurnIds = <String>{};

    for (final volumeNumber in parsed.volumeNumbers) {
      final volume = validated.volumes
          .where((item) => item.volumeNumber == volumeNumber)
          .firstOrNull;
      if (volume == null) continue;
      for (final turnId in volume.turnIds) {
        if (turnById.containsKey(turnId)) selectedTurnIds.add(turnId);
        if (selectedTurnIds.length >= boundedMaxRecalledTurns) break;
      }
      if (selectedTurnIds.length >= boundedMaxRecalledTurns) break;
    }

    final boundedQuery = recentQueryText.length <= _maxDirectiveInputChars
        ? recentQueryText
        : recentQueryText.substring(recentQueryText.length - _maxDirectiveInputChars);
    final queryTerms = <String>{...parsed.keywords, ...extractKeywords(boundedQuery).take(6)};
    if (selectedTurnIds.length < boundedMaxRecalledTurns && queryTerms.isNotEmpty) {
      final scored = <({String turnId, int score})>[];
      for (final volume in validated.volumes) {
        for (final turnId in volume.turnIds) {
          if (selectedTurnIds.contains(turnId)) continue;
          final turn = turnById[turnId];
          if (turn == null) continue;
          final haystack = [
            if (turn.userVisibility.includedInHistory) turn.userText,
            if (turn.assistantVisibility.includedInHistory) turn.assistantText,
          ].join(' ');
          var score = 0;
          for (final term in queryTerms) {
            if (term.length >= 2 && haystack.contains(term)) score += term.length;
          }
          if (score > 0) scored.add((turnId: turnId, score: score));
        }
      }
      scored.sort((a, b) => b.score.compareTo(a.score));
      for (final hit in scored) {
        if (selectedTurnIds.length >= boundedMaxRecalledTurns) break;
        selectedTurnIds.add(hit.turnId);
      }
    }

    if (selectedTurnIds.isEmpty) return buffer.toString().trimRight();
    final excerpts = <String>[];
    var usedChars = 0;
    for (final turnId in selectedTurnIds) {
      final turn = turnById[turnId];
      if (turn == null) continue;
      final snippet = StringBuffer();
      if (turn.userVisibility.includedInHistory && turn.userText.trim().isNotEmpty) {
        snippet.writeln('用户：${_clip(turn.userText.trim(), 360)}');
      }
      if (turn.assistantVisibility.includedInHistory && turn.assistantText.trim().isNotEmpty) {
        snippet.writeln('角色：${_clip(turn.assistantText.trim(), 520)}');
      }
      final text = snippet.toString().trim();
      if (text.isEmpty) continue;
      if (usedChars + text.length > boundedMaxRecallChars && excerpts.isNotEmpty) break;
      final clipped = _clip(text, boundedMaxRecallChars - usedChars);
      if (clipped.isEmpty) break;
      excerpts.add(clipped);
      usedChars += clipped.length;
      if (usedChars >= boundedMaxRecallChars) break;
    }
    if (excerpts.isNotEmpty) {
      writeBounded('\n[主动召回的早期原文片段]\n');
      for (var index = 0; index < excerpts.length; index++) {
        if (index > 0) writeBounded('\n---\n');
        writeBounded(excerpts[index]);
        writeBounded('\n');
      }
    }
    return buffer.toString().trimRight();
  }

  static String _clip(String text, int maxChars) {
    if (maxChars <= 0 || text.isEmpty) return '';
    if (text.length <= maxChars) return text;
    if (maxChars == 1) return '…';
    var end = maxChars - 1;
    final last = text.codeUnitAt(end - 1);
    if (last >= 0xD800 && last <= 0xDBFF) end--;
    return '${text.substring(0, end)}…';
  }
}
