// 按词条选择对话与角色人设来源扫描关键词，正则仅经可中止的匹配器执行。
import '../models/worldbook_compatibility.dart';
import '../models/worldbook_entry.dart';
import '../models/worldbook_scan_settings.dart';
import 'regex_matcher.dart';
import 'regex_pattern.dart';

final class WorldbookKeywordScanner {
  WorldbookKeywordScanner(
    this._messages,
    this._settings,
    this._expand, {
    Map<WorldbookMatchSource, String> sources = const {},
  }) : _sources = sources;
  final List<String> _messages;
  final Map<WorldbookMatchSource, String> _sources;
  final _expandedSources = <WorldbookMatchSource, String>{};
  final WorldbookScanSettings _settings;
  final String Function(String) _expand;
  final _recursion = <String>[];
  final _texts = <int, String>{};
  final _matches = <(String, String), bool>{};
  final _invalidPatterns = <String>{};
  var _depth = 0;
  var _includeRecursion = false;
  bool get hasRecursion => _recursion.isNotEmpty;

  void beginPass(int depth, bool includeRecursion) {
    _depth = depth;
    _includeRecursion = includeRecursion;
    _texts.clear();
    _matches.clear();
  }

  void addRecursion(List<String> texts) {
    _recursion.addAll(texts);
    _texts.clear();
  }

  String? _textFor(WorldbookEntry entry) {
    final depth = (entry.scanDepth ?? _depth).clamp(
      0,
      WorldbookEntry.maxScanDepth,
    );
    if (depth <= 0) return null;
    final history = _texts[depth] ??= [
      ..._messages
          .skip((_messages.length - depth).clamp(0, _messages.length))
          .toList()
          .reversed,
    ].join('\n');
    return [
      history,
      for (final source in _sourceOrder)
        if (entry.compatibility.matchSources.contains(source) &&
            _sourceText(source).isNotEmpty)
          _sourceText(source),
      if (_includeRecursion) ..._recursion,
    ].join('\n\u0001');
  }

  String _sourceText(WorldbookMatchSource source) =>
      _expandedSources[source] ??= _expand(_sources[source] ?? '').trim();

  /// Compatibility path for synchronous offline callers: valid regex keys do
  /// not match. Matching untrusted expressions is never attempted here.
  bool matches(WorldbookEntry entry) {
    final text = _textFor(entry);
    if (text == null) return false;
    bool has(String raw) {
      final key = _expand(raw).trim();
      if (key.isEmpty || _validRegex(key)) return false;
      return _literal(text, key, entry);
    }

    if (!entry.keys.any(has)) return false;
    return entry.secondaryKeys.isEmpty ||
        switch (entry.logic) {
          WorldbookKeyLogic.andAny => entry.secondaryKeys.any(has),
          WorldbookKeyLogic.andAll => entry.secondaryKeys.every(has),
          WorldbookKeyLogic.notAny => !entry.secondaryKeys.any(has),
          WorldbookKeyLogic.notAll => !entry.secondaryKeys.every(has),
        };
  }

  Future<bool> matchesAsync(WorldbookEntry entry, RegexMatcher? matcher) async {
    final text = _textFor(entry);
    if (text == null) return false;
    Future<bool> has(String raw) async {
      final key = _expand(raw).trim();
      if (key.isEmpty) return false;
      final pattern = _invalidPatterns.contains(key) ? null : _pattern(key);
      if (pattern != null) {
        final cached = _matches[(text, key)];
        if (cached != null) return cached;
        if (matcher == null) throw const RegexFailure(RegexFailureKind.timeout);
        try {
          final hits = (await matcher.find(pattern, [text])).single;
          final flags = key.substring(key.lastIndexOf('/') + 1);
          return _matches[(text, key)] =
              hits.isNotEmpty &&
              (!flags.contains('y') || hits.first.start == 0);
        } on RegexFailure catch (failure) {
          if (failure.kind != RegexFailureKind.invalid) rethrow;
          _invalidPatterns.add(key);
        }
      }
      return _literal(text, key, entry);
    }

    if (!await _any(entry.keys, has)) return false;
    if (entry.secondaryKeys.isEmpty) return true;
    return switch (entry.logic) {
      WorldbookKeyLogic.andAny => await _any(entry.secondaryKeys, has),
      WorldbookKeyLogic.andAll => await _every(entry.secondaryKeys, has),
      WorldbookKeyLogic.notAny => !await _any(entry.secondaryKeys, has),
      WorldbookKeyLogic.notAll => !await _every(entry.secondaryKeys, has),
    };
  }

  bool _literal(String text, String rawKey, WorldbookEntry entry) {
    final sensitive = entry.caseSensitive ?? _settings.caseSensitive;
    if (!sensitive) text = text.toLowerCase();
    final key = sensitive ? rawKey : rawKey.toLowerCase();
    final whole = entry.matchWholeWords ?? _settings.matchWholeWords;
    if (!whole || key.contains(_whitespace)) return text.contains(key);
    for (var at = text.indexOf(key); at >= 0; at = text.indexOf(key, at + 1)) {
      final end = at + key.length;
      if ((at == 0 || !_isWordUnit(text.codeUnitAt(at - 1))) &&
          (end == text.length || !_isWordUnit(text.codeUnitAt(end)))) {
        return true;
      }
    }
    return false;
  }
}

const _sourceOrder = [
  WorldbookMatchSource.personaDescription,
  WorldbookMatchSource.characterDescription,
  WorldbookMatchSource.characterPersonality,
  WorldbookMatchSource.characterDepthPrompt,
  WorldbookMatchSource.scenario,
  WorldbookMatchSource.creatorNotes,
];

final _whitespace = RegExp(r'\s');
bool _isWordUnit(int unit) =>
    (unit >= 0x30 && unit <= 0x39) ||
    (unit >= 0x41 && unit <= 0x5a) ||
    (unit >= 0x61 && unit <= 0x7a) ||
    unit == 0x5f;

bool _validRegex(String key) {
  final pattern = _pattern(key);
  if (pattern == null) return false;
  try {
    pattern.compile();
    return true;
  } on FormatException {
    return false;
  }
}

RegexPattern? _pattern(String key) {
  if (!key.startsWith('/')) return null;
  final close = key.lastIndexOf('/');
  if (close < 2) return null;
  final flags = key.substring(close + 1);
  final letters = flags.split('');
  if (letters.toSet().length != letters.length ||
      letters.any((letter) => !'gimsuy'.contains(letter))) {
    return null;
  }
  final source = key.substring(1, close);
  var backslashes = 0;
  for (var index = 0; index < source.length; index++) {
    if (source[index] == '/' && backslashes.isEven) return null;
    if (source[index] == r'\') {
      backslashes++;
    } else {
      backslashes = 0;
    }
  }
  return RegexPattern(
    source: source.replaceAll(r'\/', '/'),
    ignoreCase: flags.contains('i'),
    multiLine: flags.contains('m'),
    dotAll: flags.contains('s'),
    unicode: flags.contains('u'),
  );
}

Future<bool> _any(List<String> keys, Future<bool> Function(String) has) async {
  for (final key in keys) {
    if (await has(key)) return true;
  }
  return false;
}

Future<bool> _every(
  List<String> keys,
  Future<bool> Function(String) has,
) async {
  for (final key in keys) {
    if (!await has(key)) return false;
  }
  return true;
}
