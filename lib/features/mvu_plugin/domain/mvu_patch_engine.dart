// 解析安全子集 MVU 指令，并将不可变补丁与当前选中 Swipe 的变量事务绑定。
import 'dart:convert';

import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/variables/variable_values.dart';

enum MvuPatchKind { set, add, assign, remove }

final class MvuPatch {
  MvuPatch({required this.kind, required this.path, Object? value})
    : value = _MvuValueBudget().freeze(value, 0);

  const MvuPatch._({
    required this.kind,
    required this.path,
    required this.value,
  });

  final MvuPatchKind kind;
  final String path;
  final Object? value;
}

final class MvuDiagnostic {
  const MvuDiagnostic(this.message);
  final String message;
}

final class MvuPatchBatch {
  factory MvuPatchBatch({
    required String turnId,
    required int swipeIndex,
    required List<MvuPatch> patches,
    List<MvuDiagnostic> diagnostics = const [],
  }) {
    if (turnId.isEmpty || turnId.length > 256 || swipeIndex < 0) {
      throw ArgumentError('Invalid MVU batch identity');
    }
    final accepted = patches.take(MvuPatchEngine.maxPatches).toList();
    final safeDiagnostics = diagnostics
        .take(MvuPatchEngine.maxDiagnostics)
        .toList();
    if (accepted.length < patches.length &&
        safeDiagnostics.length < MvuPatchEngine.maxDiagnostics) {
      safeDiagnostics.add(const MvuDiagnostic('补丁数量超过上限'));
    }
    final budget = _MvuValueBudget();
    final frozenPatches = <MvuPatch>[];
    for (final patch in accepted) {
      budget.addUtf8(patch.path);
      frozenPatches.add(
        MvuPatch._(
          kind: patch.kind,
          path: patch.path,
          value: budget.freeze(patch.value, 0),
        ),
      );
    }
    return MvuPatchBatch._(
      turnId: turnId,
      swipeIndex: swipeIndex,
      patches: List.unmodifiable(frozenPatches),
      diagnostics: List.unmodifiable(safeDiagnostics),
    );
  }

  const MvuPatchBatch._({
    required this.turnId,
    required this.swipeIndex,
    required this.patches,
    required this.diagnostics,
  });

  final String turnId;
  final int swipeIndex;
  final List<MvuPatch> patches;
  final List<MvuDiagnostic> diagnostics;
}

final class MvuApplyResult {
  MvuApplyResult(
    Map<String, Object?> variables,
    List<MvuDiagnostic> diagnostics,
  ) : variables = Map.unmodifiable(variables),
      diagnostics = List.unmodifiable(
        diagnostics.take(MvuPatchEngine.maxDiagnostics),
      );

  final Map<String, Object?> variables;
  final List<MvuDiagnostic> diagnostics;
}

final class MvuVariableSnapshot {
  MvuVariableSnapshot({
    required this.turnId,
    required this.swipeIndex,
    required Map<String, Object?> variables,
    List<MvuDiagnostic> diagnostics = const [],
  }) : variables = Map.unmodifiable(variables),
       diagnostics = List.unmodifiable(
         diagnostics.take(MvuPatchEngine.maxDiagnostics),
       );

  final String turnId;
  final int swipeIndex;
  final Map<String, Object?> variables;
  final List<MvuDiagnostic> diagnostics;
}

/// Replays selected replies from a frozen base every time it projects a state.
///
/// This makes an edit, swipe selection, fork, or rollback authoritative: stale
/// snapshots are never accumulated and an additive patch is never replayed
/// twice for the same immutable history.
final class MvuVariableTimeline {
  MvuVariableTimeline._({
    required Map<String, Object?> baseVariables,
    required List<ChatTurn> turns,
    required this.engine,
  }) : _baseVariables = VariableValues(baseVariables).entries,
       _turns = List.unmodifiable(turns);

  factory MvuVariableTimeline.replay({
    required Map<String, Object?> baseVariables,
    required List<ChatTurn> turns,
    MvuPatchEngine engine = const MvuPatchEngine(),
  }) => MvuVariableTimeline._(
    baseVariables: baseVariables,
    turns: turns,
    engine: engine,
  );

  final Map<String, Object?> _baseVariables;
  final List<ChatTurn> _turns;
  final MvuPatchEngine engine;

  MvuVariableSnapshot? forSelection(String turnId, int swipeIndex) {
    final targetIndex = _turns.indexWhere((turn) => turn.id == turnId);
    if (targetIndex < 0 ||
        swipeIndex < 0 ||
        swipeIndex >= _turns[targetIndex].replies.length) {
      return null;
    }
    var variables = _baseVariables;
    final diagnostics = <MvuDiagnostic>[];
    for (var index = 0; index <= targetIndex; index++) {
      final turn = _turns[index];
      final selected = index == targetIndex ? swipeIndex : turn.selectedReply;
      if (selected < 0 || selected >= turn.replies.length) {
        diagnostics.add(const MvuDiagnostic('忽略无效的 Swipe 选择'));
        continue;
      }
      final reply = turn.replies[selected];
      if (reply.status != ChatTurnStatus.complete) {
        diagnostics.add(const MvuDiagnostic('未完成回复不提交变量事务'));
        continue;
      }
      final batch = engine.parse(
        reply.text,
        turnId: turn.id,
        swipeIndex: selected,
      );
      final applied = applyMvuPatch(variables, batch);
      variables = applied.variables;
      diagnostics.addAll(applied.diagnostics);
    }
    return MvuVariableSnapshot(
      turnId: turnId,
      swipeIndex: swipeIndex,
      variables: variables,
      diagnostics: diagnostics,
    );
  }
}

final class MvuPatchEngine {
  const MvuPatchEngine();
  static const maxInputBytes = 512 * 1024;
  static const maxBlockBytes = 256 * 1024;
  static const maxPatches = 1024;
  static const maxBlocks = 64;
  static const maxDiagnostics = 128;
  static const _openingTag = '<UpdateVariable>';
  static final _opening = RegExp(_openingTag, caseSensitive: false);
  static final _closing = RegExp(r'</UpdateVariable>', caseSensitive: false);

  /// 检查已校验的 UTF-16 区间，不分配正文切片或读取区间外文本。
  static bool hasOpeningIn(String text, {required int start, required int end}) {
    for (var i = start; i <= end - _openingTag.length; i++) {
      if (text.codeUnitAt(i) == 0x3c && _opening.matchAsPrefix(text, i) != null) {
        return true;
      }
    }
    return false;
  }

  MvuPatchBatch parse(
    String text, {
    required String turnId,
    required int swipeIndex,
  }) {
    final patches = <MvuPatch>[];
    final diagnostics = <MvuDiagnostic>[];
    if (text.length > maxInputBytes || utf8.encode(text).length > maxInputBytes) {
      return MvuPatchBatch(
        turnId: turnId,
        swipeIndex: swipeIndex,
        patches: const [],
        diagnostics: const [MvuDiagnostic('回复文本超过 MVU 解析上限')],
      );
    }
    var blockCount = 0;
    final blocks = _blockBodies(text);
    for (final block in blocks) {
      if (++blockCount > maxBlocks) {
        diagnostics.add(const MvuDiagnostic('MVU 指令块数量超过上限'));
        break;
      }
      final body = text.substring(block.start, block.end);
      if (body.length > maxBlockBytes ||
          utf8.encode(body).length > maxBlockBytes) {
        diagnostics.add(const MvuDiagnostic('补丁块超过大小上限'));
        continue;
      }
      try {
        _parseBlock(body, patches, diagnostics);
      } on FormatException {
        diagnostics.add(const MvuDiagnostic('MVU 指令或注释未闭合'));
      }
      if (patches.length >= maxPatches) {
        if (blocks.skip(blockCount).isNotEmpty) {
          diagnostics.add(const MvuDiagnostic('补丁数量超过上限'));
        }
        break;
      }
    }
    if (_opening.allMatches(text).skip(blockCount).isNotEmpty) {
      diagnostics.add(const MvuDiagnostic('忽略未闭合的 MVU 指令块'));
    }
    return MvuPatchBatch(
      turnId: turnId,
      swipeIndex: swipeIndex,
      patches: patches,
      diagnostics: diagnostics,
    );
  }

  // 逐段查询闭合标记，避免连续未闭合的起始标记反复扫描同一尾部。
  static Iterable<({int start, int end})> _blockBodies(String text) sync* {
    var cursor = 0;
    for (final opening in _opening.allMatches(text)) {
      if (opening.start < cursor) continue;
      final closing = _closing.allMatches(text, opening.end).firstOrNull;
      if (closing == null) break;
      cursor = closing.end;
      yield (start: opening.end, end: closing.start);
    }
  }

  static String stripMvuBlocks(String text) {
    final output = StringBuffer();
    var cursor = 0;
    for (final block in _blockBodies(text)) {
      output.write(text.substring(cursor, block.start - _openingTag.length));
      cursor = block.end + '</UpdateVariable>'.length;
    }
    output.write(text.substring(cursor));
    var result = output.toString();
    final opening = result.toLowerCase().indexOf('<updatevariable>');
    if (opening >= 0) {
      result = result.substring(0, opening);
    }
    return result.trim();
  }

  static void _parseBlock(
    String body,
    List<MvuPatch> patches,
    List<MvuDiagnostic> diagnostics,
  ) {
    final trimmed = body.trim();
    if (trimmed.startsWith('[') || trimmed.startsWith('{')) {
      try {
        final decoded = jsonDecode(trimmed);
        final rows = switch (decoded) {
          List<Object?> list => list,
          Map<String, Object?> map
              when map.length == 1 && map['json_patch'] is List<Object?> =>
            map['json_patch']! as List<Object?>,
          Map<String, Object?> map when map['op'] is String => <Object?>[map],
          _ => throw const FormatException(),
        };
        for (final row in rows) {
          if (patches.length >= maxPatches) {
            diagnostics.add(const MvuDiagnostic('补丁数量超过上限'));
            return;
          }
          final patch = _jsonPatch(row);
          if (patch == null) {
            diagnostics.add(const MvuDiagnostic('JSON Patch 格式无效'));
          } else {
            patches.add(patch);
          }
        }
        return;
      } on Object {
        diagnostics.add(const MvuDiagnostic('JSON Patch 格式无效'));
        return;
      }
    }
    _scanCalls(body, patches, diagnostics);
  }

  static MvuPatch? _jsonPatch(Object? row) {
    if (row is! Map<String, dynamic>) {
      return null;
    }
    final op = row['op'];
    final path = row['path'];
    if (op is! String || path is! String) {
      return null;
    }
    final kind = switch (op) {
      'remove' => MvuPatchKind.remove,
      'add' || 'replace' || 'set' => MvuPatchKind.set,
      _ => null,
    };
    if (kind == null ||
        (kind != MvuPatchKind.remove && !row.containsKey('value'))) {
      return null;
    }
    try {
      return MvuPatch(kind: kind, path: path, value: row['value']);
    } on Object {
      return null;
    }
  }

  static void _scanCalls(
    String body,
    List<MvuPatch> patches,
    List<MvuDiagnostic> diagnostics,
  ) {
    var cursor = 0;
    while (cursor < body.length) {
      cursor = _skipTrivia(body, cursor);
      if (cursor >= body.length) {
        return;
      }
      if (body[cursor] == '<') {
        final close = body.indexOf('>', cursor + 1);
        if (close < 0) {
          break;
        }
        cursor = close + 1;
        continue;
      }
      if (!body.startsWith('_.', cursor)) {
        diagnostics.add(const MvuDiagnostic('忽略不支持的 MVU 语法'));
        return;
      }
      try {
        final invocation = _readInvocation(body, cursor);
        if (patches.length >= maxPatches) {
          diagnostics.add(const MvuDiagnostic('补丁数量超过上限'));
          return;
        }
        patches.add(invocation.patch);
        cursor = invocation.next;
      } on Object {
        diagnostics.add(const MvuDiagnostic('MVU 指令参数无效'));
        return;
      }
    }
    if (cursor < body.length) {
      diagnostics.add(const MvuDiagnostic('忽略不完整的 MVU 语法'));
    }
  }

  static _Invocation _readInvocation(String source, int start) {
    var cursor = start + 2;
    final methodStart = cursor;
    while (cursor < source.length &&
        _isIdentifierPart(source.codeUnitAt(cursor))) {
      cursor++;
    }
    final method = source.substring(methodStart, cursor);
    final kind = switch (method) {
      'set' => MvuPatchKind.set,
      'add' => MvuPatchKind.add,
      'assign' => MvuPatchKind.assign,
      _ => throw const FormatException(),
    };
    cursor = _skipWhitespace(source, cursor);
    if (cursor >= source.length || source[cursor] != '(') {
      throw const FormatException();
    }
    cursor = _skipWhitespace(source, cursor + 1);
    final path = _readMvuString(source, cursor);
    cursor = _skipWhitespace(source, path.next);
    if (cursor >= source.length || source[cursor] != ',') {
      throw const FormatException();
    }
    final value = _MvuValueParser(source, cursor + 1).parseValue();
    cursor = _skipWhitespace(source, value.next);
    if (cursor >= source.length || source[cursor] != ')') {
      throw const FormatException();
    }
    cursor++;
    if (cursor < source.length && source[cursor] == ';') {
      cursor++;
    }
    return _Invocation(
      MvuPatch(kind: kind, path: path.value, value: value.value),
      cursor,
    );
  }
}

/// MVU 初始变量的纯函数工具：`[initvar]` JSON 正文、`$meta` 剥除、尖括号宏与旧版损坏树修复。
abstract final class MvuInitvar {
  static const metaKey = r'$meta';
  static final _macro = RegExp(
    r'\{\{\s*(user|char)\s*\}\}|<\s*(user|char)\s*>',
    caseSensitive: false,
  );

  /// 正文以 `{` 开头时按 JSON 对象解析并递归剥除 `$meta`；不是合法 JSON 对象返回 null，
  /// 由调用方继续尝试 YAML。
  static Map<String, Object?>? parseJsonBody(String body) {
    final trimmed = body.trim();
    if (!trimmed.startsWith('{')) return null;
    final Object? decoded;
    try {
      decoded = jsonDecode(trimmed);
    } on FormatException {
      return null;
    }
    if (decoded is! Map<String, Object?>) return null;
    return stripMeta(decoded) as Map<String, Object?>;
  }

  /// 递归移除所有层级的 `$meta` 键，其余结构原样复制。
  static Object? stripMeta(Object? node) {
    if (node is Map) {
      return <String, Object?>{
        for (final entry in node.entries)
          if (entry.key != metaKey) entry.key.toString(): stripMeta(entry.value),
      };
    }
    if (node is List) return <Object?>[for (final item in node) stripMeta(item)];
    return node;
  }

  /// 把字符串值中的 `{{user}}`/`{{char}}` 与 `<user>`/`<char>` 换成实名，键名不变。
  static Object? substituteMacros(
    Object? node, {
    required String userName,
    required String charName,
  }) {
    if (node is String) {
      return node.replaceAllMapped(
        _macro,
        (match) => (match[1] ?? match[2])!.toLowerCase() == 'user'
            ? userName
            : charName,
      );
    }
    if (node is Map) {
      return <String, Object?>{
        for (final entry in node.entries)
          entry.key.toString(): substituteMacros(
            entry.value,
            userName: userName,
            charName: charName,
          ),
      };
    }
    if (node is List) {
      return <Object?>[
        for (final item in node)
          substituteMacros(item, userName: userName, charName: charName),
      ];
    }
    return node;
  }

  /// 旧版按行拆 JSON 产生的树：所有键都带引号，且至少一个值是孤立的 `{` 或 `[`。
  /// 这类树已丢失嵌套和闭合行，只能识别后从 `[initvar]` 原文重建。
  static bool isLineSplitJson(Map<String, Object?> tree) =>
      tree.isNotEmpty &&
      tree.keys.every((key) => key.startsWith('"')) &&
      tree.values.any((value) => value == '{' || value == '[');

  /// 现有树缺失或是按行误拆的损坏树时，用 `[initvar]` JSON 正文重建并替换宏；
  /// 健康的现有树原样返回，不覆盖剧情已推进的状态。
  static Map<String, Object?>? seed(
    Map<String, Object?>? existing, {
    required String initvarBody,
    required String userName,
    required String charName,
  }) {
    if (existing != null && !isLineSplitJson(existing)) return existing;
    final parsed = parseJsonBody(initvarBody);
    if (parsed == null) return existing;
    try {
      return VariableValues(
        substituteMacros(parsed, userName: userName, charName: charName)
            as Map<String, Object?>,
      ).entries;
    } on Object {
      return existing;
    }
  }
}

/// Applies a bounded batch without mutating the base. [atomic] rejects the
/// entire batch on any parse or application diagnostic; the default skips
/// only the individual invalid operations for existing callers.
MvuApplyResult applyMvuPatch(
  Map<String, Object?> baseVariables,
  MvuPatchBatch batch, {
  bool atomic = false,
}) {
  final diagnostics = <MvuDiagnostic>[...batch.diagnostics];
  if (atomic && diagnostics.isNotEmpty) {
    return MvuApplyResult(baseVariables, diagnostics);
  }
  Map<String, Object?> current;
  try {
    current = VariableValues(baseVariables).entries;
    if (_containsUnsafeKey(current)) {
      throw const FormatException();
    }
  } on Object {
    return MvuApplyResult(atomic ? baseVariables : const {}, <MvuDiagnostic>[
      ...diagnostics,
      const MvuDiagnostic('基础变量无效'),
    ]);
  }
  final original = current;
  final patches = batch.patches.take(MvuPatchEngine.maxPatches);
  for (final patch in patches) {
    try {
      final parts = _segments(patch.path);
      final mutable = _thaw(current);
      _applyNode(mutable, parts, 0, patch);
      current = VariableValues(mutable).entries;
    } on Object {
      diagnostics.add(MvuDiagnostic('跳过非法或超限路径：${_safePath(patch.path)}'));
      if (atomic) return MvuApplyResult(original, diagnostics);
    }
  }
  return MvuApplyResult(current, diagnostics);
}

Object? _applyNode(
  Object? node,
  List<String> parts,
  int offset,
  MvuPatch patch,
) {
  final key = parts[offset];
  if (node is Map<String, Object?>) {
    final exists = node.containsKey(key);
    if (offset == parts.length - 1) {
      switch (patch.kind) {
        case MvuPatchKind.remove:
          if (!exists) {
            throw const FormatException();
          }
          node.remove(key);
          break;
        case MvuPatchKind.add:
          node[key] = _addValue(node[key], patch.value);
          break;
        case MvuPatchKind.assign:
          if (patch.value is! Map<String, Object?>) {
            throw const FormatException();
          }
          final old = node[key];
          if (old != null && old is! Map<String, Object?>) {
            throw const FormatException();
          }
          node[key] = <String, Object?>{
            ...?(old as Map<String, Object?>?),
            ...patch.value! as Map<String, Object?>,
          };
          break;
        case MvuPatchKind.set:
          node[key] = _setValue(node[key], patch.value);
          break;
      }
      return node;
    }
    final child = exists ? node[key] : <String, Object?>{};
    node[key] = _applyNode(child, parts, offset + 1, patch);
    return node;
  }
  if (node is List<Object?>) {
    final index = _listIndex(key);
    if (offset == parts.length - 1) {
      switch (patch.kind) {
        case MvuPatchKind.remove:
          if (index >= node.length) {
            throw const FormatException();
          }
          node.removeAt(index);
          break;
        case MvuPatchKind.add:
          if (index >= node.length) {
            throw const FormatException();
          }
          node[index] = _addValue(node[index], patch.value);
          break;
        case MvuPatchKind.assign:
          if (patch.value is! Map<String, Object?>) {
            throw const FormatException();
          }
          final old = index < node.length ? node[index] : null;
          if (old != null && old is! Map<String, Object?>) {
            throw const FormatException();
          }
          if (index > node.length) {
            throw const FormatException();
          }
          final assigned = <String, Object?>{
            ...?(old as Map<String, Object?>?),
            ...patch.value! as Map<String, Object?>,
          };
          if (index == node.length) {
            node.add(assigned);
          } else {
            node[index] = assigned;
          }
          break;
        case MvuPatchKind.set:
          if (index > node.length) {
            throw const FormatException();
          }
          if (index == node.length) {
            node.add(patch.value);
          } else {
            node[index] = _setValue(node[index], patch.value);
          }
          break;
      }
      return node;
    }
    if (index >= node.length) {
      throw const FormatException();
    }
    node[index] = _applyNode(node[index], parts, offset + 1, patch);
    return node;
  }
  throw const FormatException();
}

/// MVU 的 `[值, "说明"]` 二元组：第 1 项是给模型看的说明文字，补丁只改第 0 项。
bool isMvuValueWithDescription(Object? value) =>
    value is List<Object?> &&
    value.length == 2 &&
    value[1] is String &&
    value[0] is! List<Object?> &&
    value[0] is! Map<String, Object?>;

/// 新值是数组或对象时整体替换；标量写进二元组第 0 项并保留说明。
Object? _setValue(Object? old, Object? value) {
  if (isMvuValueWithDescription(old) &&
      value is! List<Object?> &&
      value is! Map<String, Object?>) {
    final pair = old! as List<Object?>;
    return <Object?>[value, pair[1]];
  }
  return value;
}

Object? _addValue(Object? old, Object? delta) {
  if (isMvuValueWithDescription(old)) {
    final pair = old! as List<Object?>;
    return <Object?>[_addValue(pair[0], delta), pair[1]];
  }
  if (old is! num || delta is! num) {
    throw const FormatException();
  }
  final sum = old + delta;
  if (!sum.isFinite) {
    throw const FormatException();
  }
  return sum;
}

int _listIndex(String value) {
  if (value.isEmpty ||
      (value.length > 1 && value.startsWith('0')) ||
      value.length > 4) {
    throw const FormatException();
  }
  final index = int.tryParse(value);
  if (index == null || index < 0 || index > 1023) {
    throw const FormatException();
  }
  return index;
}

List<String> _segments(String path) {
  final parts = path.startsWith('/')
      ? path.substring(1).split('/').map(_decodePointer).toList()
      : path.split('.');
  if (parts.isEmpty ||
      parts.length > VariableValues.maxDepth ||
      parts.any(
        (part) =>
            part.isEmpty ||
            part.length > VariableValues.maxKeyLength ||
            const {'__proto__', 'constructor', 'prototype'}.contains(part),
      )) {
    throw const FormatException();
  }
  return parts;
}

String _decodePointer(String value) {
  final result = StringBuffer();
  for (var index = 0; index < value.length; index++) {
    if (value[index] != '~') {
      result.write(value[index]);
      continue;
    }
    if (++index >= value.length) {
      throw const FormatException();
    }
    result.write(switch (value[index]) {
      '0' => '~',
      '1' => '/',
      _ => throw const FormatException(),
    });
  }
  return result.toString();
}

Map<String, Object?> _thaw(Map<String, Object?> source) => {
  for (final entry in source.entries) entry.key: _thawValue(entry.value),
};

Object? _thawValue(Object? value) => value is Map<String, Object?>
    ? _thaw(value)
    : value is List<Object?>
    ? <Object?>[for (final child in value) _thawValue(child)]
    : value;

bool _containsUnsafeKey(Object? value) {
  if (value is Map<String, Object?>) {
    for (final entry in value.entries) {
      if (const {'__proto__', 'constructor', 'prototype'}.contains(entry.key) ||
          _containsUnsafeKey(entry.value)) {
        return true;
      }
    }
  } else if (value is List<Object?>) {
    for (final child in value) {
      if (_containsUnsafeKey(child)) {
        return true;
      }
    }
  }
  return false;
}

String _safePath(String path) {
  final cleaned = path.replaceAll(RegExp(r'[\x00-\x1f\x7f]'), '?');
  return cleaned.length <= 160 ? cleaned : '${cleaned.substring(0, 160)}...';
}

final class _Invocation {
  const _Invocation(this.patch, this.next);
  final MvuPatch patch;
  final int next;
}

final class _StringRead {
  const _StringRead(this.value, this.next);
  final String value;
  final int next;
}

final class _ValueRead {
  const _ValueRead(this.value, this.next);
  final Object? value;
  final int next;
}

final class _MvuValueParser {
  _MvuValueParser(this.source, this.cursor);

  final String source;
  int cursor;
  int _depth = 0;

  _ValueRead parseValue() {
    final result = _value();
    return _ValueRead(result.value, result.next);
  }

  _ValueRead _value() {
    if (++_depth > VariableValues.maxDepth) {
      throw const FormatException();
    }
    cursor = _skipWhitespace(source, cursor);
    if (cursor >= source.length) {
      throw const FormatException();
    }
    final result = switch (source[cursor]) {
      "'" || '"' => _stringValue(),
      '[' => _arrayValue(),
      '{' => _objectValue(),
      _ => _primitiveValue(),
    };
    _depth--;
    return result;
  }

  _ValueRead _stringValue() {
    final result = _readMvuString(source, cursor);
    return _ValueRead(result.value, result.next);
  }

  _ValueRead _arrayValue() {
    cursor++;
    cursor = _skipWhitespace(source, cursor);
    final values = <Object?>[];
    if (cursor < source.length && source[cursor] == ']') {
      return _ValueRead(List.unmodifiable(values), cursor + 1);
    }
    while (true) {
      final value = _value();
      values.add(value.value);
      cursor = _skipWhitespace(source, value.next);
      if (cursor >= source.length) {
        throw const FormatException();
      }
      if (source[cursor] == ']') {
        return _ValueRead(List.unmodifiable(values), cursor + 1);
      }
      if (source[cursor] != ',') {
        throw const FormatException();
      }
      cursor = _skipWhitespace(source, cursor + 1);
      if (cursor < source.length && source[cursor] == ']') {
        return _ValueRead(List.unmodifiable(values), cursor + 1);
      }
    }
  }

  _ValueRead _objectValue() {
    cursor++;
    cursor = _skipWhitespace(source, cursor);
    final values = <String, Object?>{};
    if (cursor < source.length && source[cursor] == '}') {
      return _ValueRead(Map<String, Object?>.unmodifiable(values), cursor + 1);
    }
    while (true) {
      cursor = _skipWhitespace(source, cursor);
      final key = switch (cursor < source.length ? source[cursor] : '') {
        "'" || '"' => _readMvuString(source, cursor),
        _ => _identifierKeyAt(cursor),
      };
      cursor = _skipWhitespace(source, key.next);
      if (cursor >= source.length || source[cursor] != ':') {
        throw const FormatException();
      }
      cursor++;
      final value = _value();
      if (values.containsKey(key.value)) {
        throw const FormatException();
      }
      values[key.value] = value.value;
      cursor = _skipWhitespace(source, value.next);
      if (cursor >= source.length) {
        throw const FormatException();
      }
      if (source[cursor] == '}') {
        return _ValueRead(
          Map<String, Object?>.unmodifiable(values),
          cursor + 1,
        );
      }
      if (source[cursor] != ',') {
        throw const FormatException();
      }
      cursor = _skipWhitespace(source, cursor + 1);
      if (cursor < source.length && source[cursor] == '}') {
        return _ValueRead(
          Map<String, Object?>.unmodifiable(values),
          cursor + 1,
        );
      }
    }
  }

  _ValueRead _primitiveValue() {
    final start = cursor;
    while (cursor < source.length &&
        (_isIdentifierPart(source.codeUnitAt(cursor)) ||
            source[cursor] == '-' ||
            source[cursor] == '+' ||
            source[cursor] == '.')) {
      cursor++;
    }
    final token = source.substring(start, cursor);
    return switch (token) {
      'true' => _ValueRead(true, cursor),
      'false' => _ValueRead(false, cursor),
      'null' || 'undefined' => _ValueRead(null, cursor),
      _ => _numberPrimitive(token, cursor),
    };
  }

  static _ValueRead _numberPrimitive(String token, int next) {
    final value = num.tryParse(token);
    if (value == null || !value.isFinite) {
      throw const FormatException();
    }
    return _ValueRead(value, next);
  }

  _StringRead _identifierKeyAt(int start) {
    var cursor = start;
    while (cursor < source.length &&
        _isIdentifierPart(source.codeUnitAt(cursor))) {
      cursor++;
    }
    if (cursor == start) {
      throw const FormatException();
    }
    return _StringRead(source.substring(start, cursor), cursor);
  }
}

final class _MvuValueBudget {
  int _nodes = 0;
  int _bytes = 0;
  final Set<Object> _active = Set<Object>.identity();

  Object? freeze(Object? value, int depth) {
    if (depth > VariableValues.maxDepth || ++_nodes > VariableValues.maxNodes) {
      throw const FormatException();
    }
    if (value == null || value is bool) {
      _add(
        value == null
            ? 4
            : value == true
            ? 4
            : 5,
      );
      return value;
    }
    if (value is String) {
      if (value.length > VariableValues.maxStringLength) {
        throw const FormatException();
      }
      _addUtf8(jsonEncode(value));
      return value;
    }
    if (value is int) {
      _add(value.toString().length);
      return value;
    }
    if (value is double) {
      if (!value.isFinite) {
        throw const FormatException();
      }
      _add(value.toString().length);
      return value;
    }
    if (value is Map<Object?, Object?>) {
      if (value.length > VariableValues.maxCollectionLength ||
          !_active.add(value)) {
        throw const FormatException();
      }
      _add(2 + (value.isEmpty ? 0 : value.length - 1));
      try {
        final result = <String, Object?>{};
        for (final entry in value.entries) {
          final key = entry.key;
          if (key is! String ||
              result.containsKey(key) ||
              key.isEmpty ||
              key.length > VariableValues.maxKeyLength ||
              const {'__proto__', 'constructor', 'prototype'}.contains(key)) {
            throw const FormatException();
          }
          _addUtf8(jsonEncode(key));
          result[key] = freeze(entry.value, depth + 1);
        }
        return Map<String, Object?>.unmodifiable(result);
      } finally {
        _active.remove(value);
      }
    }
    if (value is List<Object?>) {
      if (value.length > VariableValues.maxCollectionLength ||
          !_active.add(value)) {
        throw const FormatException();
      }
      _add(2 + (value.isEmpty ? 0 : value.length - 1));
      try {
        return List<Object?>.unmodifiable([
          for (final child in value) freeze(child, depth + 1),
        ]);
      } finally {
        _active.remove(value);
      }
    }
    throw const FormatException();
  }

  void addUtf8(String value) => _addUtf8(value);

  void _addUtf8(String value) => _add(utf8.encode(value).length);

  void _add(int count) {
    _bytes += count;
    if (_bytes > VariableValues.maxBytes) {
      throw const FormatException();
    }
  }
}

_StringRead _readMvuString(String source, int start) {
  final quote = source[start];
  if (quote != "'" && quote != '"') {
    throw const FormatException();
  }
  final value = StringBuffer();
  var cursor = start + 1;
  while (cursor < source.length) {
    final code = source.codeUnitAt(cursor++);
    if (code == quote.codeUnitAt(0)) {
      return _StringRead(value.toString(), cursor);
    }
    if (code < 0x20) {
      throw const FormatException();
    }
    if (code != 0x5c) {
      value.writeCharCode(code);
      continue;
    }
    if (cursor >= source.length) {
      throw const FormatException();
    }
    final escaped = source[cursor++];
    switch (escaped) {
      case "'":
        value.write("'");
        break;
      case '"':
        value.write('"');
        break;
      case '\\':
        value.write('\\');
        break;
      case '/':
        value.write('/');
        break;
      case 'b':
        value.write('\b');
        break;
      case 'f':
        value.write('\f');
        break;
      case 'n':
        value.write('\n');
        break;
      case 'r':
        value.write('\r');
        break;
      case 't':
        value.write('\t');
        break;
      case 'u':
        final codeUnit = _readMvuHex4(source, cursor);
        cursor += 4;
        value.writeCharCode(codeUnit);
        break;
      default:
        throw const FormatException();
    }
  }
  throw const FormatException();
}

int _readMvuHex4(String source, int start) {
  if (start + 4 > source.length) {
    throw const FormatException();
  }
  final value = int.tryParse(source.substring(start, start + 4), radix: 16);
  if (value == null) {
    throw const FormatException();
  }
  return value;
}

int _skipTrivia(String source, int cursor) {
  while (cursor < source.length) {
    cursor = _skipWhitespace(source, cursor);
    if (cursor < source.length &&
        (source[cursor] == ';' || source[cursor] == ',')) {
      cursor++;
      continue;
    }
    if (source.startsWith('//', cursor)) {
      final newline = source.indexOf('\n', cursor + 2);
      cursor = newline < 0 ? source.length : newline + 1;
      continue;
    }
    if (source.startsWith('/*', cursor)) {
      final close = source.indexOf('*/', cursor + 2);
      if (close < 0) {
        throw const FormatException();
      }
      cursor = close + 2;
      continue;
    }
    return cursor;
  }
  return cursor;
}

int _skipWhitespace(String source, int cursor) {
  while (cursor < source.length &&
      (source.codeUnitAt(cursor) == 0x20 ||
          source.codeUnitAt(cursor) == 0x09 ||
          source.codeUnitAt(cursor) == 0x0a ||
          source.codeUnitAt(cursor) == 0x0d)) {
    cursor++;
  }
  return cursor;
}

bool _isIdentifierPart(int code) =>
    code == 0x24 ||
    code == 0x5f ||
    (code >= 0x30 && code <= 0x39) ||
    (code >= 0x41 && code <= 0x5a) ||
    (code >= 0x61 && code <= 0x7a);
