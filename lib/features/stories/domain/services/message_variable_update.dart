// 解析并应用 MVU 方言的楼层变量更新块。纯函数，不接触会话、存储或 UI。
//
// 卡里 AI 的回复形如：
//   <UpdateVariable>
//   <Analyze>…</Analyze>
//   <JSONPatch>[{"op":"replace","path":"/好感","value":45}]</JSONPatch>
//   </UpdateVariable>
// 本服务只负责把块解析成规范化补丁、把补丁应用到一张楼层变量表，
// 并把块在可见文本里抹成空白。块的原文保持不动，历史重演仍然可用。
import 'dart:convert';

/// One normalized operation. [path] is already split and unescaped.
enum VariablePatchOp { set, delta, insert, remove, move }

final class VariablePatch {
  const VariablePatch({
    required this.op,
    required this.path,
    this.value,
    this.from,
  });

  final VariablePatchOp op;
  final List<String> path;
  final Object? value;
  final List<String>? from;
}

final class MessageVariableUpdate {
  const MessageVariableUpdate._({
    required this.patches,
    required this.visibleText,
    required this.issues,
  });

  final List<VariablePatch> patches;

  /// Source text with every parsed block replaced by spaces (newlines kept).
  final String visibleText;

  /// Stable diagnostic codes; a non-empty list means nothing was applied.
  final List<String> issues;

  bool get hasPatch => patches.isNotEmpty;

  static const maxBlockLength = 64 * 1024;
  static const maxPatches = 256;
  static const maxPathDepth = 32;
  static const maxPathSegment = 256;
  static const maxValueDepth = 24;
  static const maxValueNodes = 8192;
  static const maxResultLength = 2 * 1024 * 1024;

  static final _open = RegExp(r'<\s*UpdateVariable\s*>', caseSensitive: false);
  static final _close = RegExp(
    r'<\s*/\s*UpdateVariable\s*>',
    caseSensitive: false,
  );
  static final _patchOpen = RegExp(
    r'<\s*(?:JSONPatch|json_patch)\s*>',
    caseSensitive: false,
  );
  static final _patchClose = RegExp(
    r'<\s*/\s*(?:JSONPatch|json_patch)\s*>',
    caseSensitive: false,
  );
  static final _controls = RegExp(r'[\x00-\x08\x0b\x0c\x0e-\x1f\x7f]');

  /// Parses every complete `<UpdateVariable>` block. A block that fails any
  /// check is reported in [issues] and left untouched in [visibleText]; the
  /// caller must then keep the stored variables unchanged.
  static MessageVariableUpdate parse(String text) {
    final patches = <VariablePatch>[];
    final issues = <String>[];
    final spans = <(int, int)>[];
    var cursor = 0;
    var failed = false;
    while (true) {
      final open = _matchFrom(_open, text, cursor);
      if (open == null) break;
      final close = _matchFrom(_close, text, open.end);
      if (close == null) {
        issues.add('unterminated_block');
        failed = true;
        break;
      }
      cursor = close.end;
      final body = text.substring(open.end, close.start);
      if (body.length > maxBlockLength) {
        issues.add('block_too_large');
        failed = true;
        continue;
      }
      final parsed = _parseBlock(body, issues);
      if (parsed == null) {
        failed = true;
        continue;
      }
      if (patches.length + parsed.length > maxPatches) {
        issues.add('too_many_patches');
        failed = true;
        continue;
      }
      patches.addAll(parsed);
      spans.add((open.start, close.end));
    }
    if (failed || spans.isEmpty) {
      return MessageVariableUpdate._(
        patches: const [],
        visibleText: text,
        issues: List.unmodifiable(issues),
      );
    }
    return MessageVariableUpdate._(
      patches: List.unmodifiable(patches),
      visibleText: _blank(text, spans),
      issues: const [],
    );
  }

  /// Applies [patches] to a copy of [variables]. Any invalid operation aborts
  /// the whole set and returns the original table with a failure code.
  static ({Map<String, Object?> values, String? failure}) apply(
    Map<String, Object?> variables,
    List<VariablePatch> patches,
  ) {
    if (patches.isEmpty) return (values: variables, failure: null);
    final working = _normalizeMap(variables);
    try {
      for (final patch in patches) {
        _applyOne(working, patch);
        if (jsonEncode(working).length > maxResultLength) {
          throw const _PatchFailure('result_too_large');
        }
      }
      return (values: working, failure: null);
    } on _PatchFailure catch (failure) {
      return (values: variables, failure: failure.code);
    } on Object {
      return (values: variables, failure: 'apply_failed');
    }
  }

  static List<VariablePatch>? _parseBlock(String body, List<String> issues) {
    final open = _patchOpen.firstMatch(body);
    if (open == null) {
      issues.add('missing_patch');
      return null;
    }
    final close = _matchFrom(_patchClose, body, open.end);
    if (close == null) {
      issues.add('unterminated_patch');
      return null;
    }
    final raw = _unfence(body.substring(open.end, close.start));
    if (raw.isEmpty) {
      issues.add('empty_patch');
      return null;
    }
    Object? decoded;
    try {
      decoded = jsonDecode(raw);
    } on FormatException {
      issues.add('invalid_json');
      return null;
    }
    if (decoded is! List) {
      issues.add('invalid_patch');
      return null;
    }
    final patches = <VariablePatch>[];
    for (final item in decoded) {
      if (item is! Map<String, Object?>) {
        issues.add('invalid_operation');
        return null;
      }
      final op = item['op'];
      final mapped = switch (op) {
        'replace' => VariablePatchOp.set,
        'delta' => VariablePatchOp.delta,
        'insert' || 'add' => VariablePatchOp.insert,
        'remove' => VariablePatchOp.remove,
        'move' => VariablePatchOp.move,
        _ => null,
      };
      if (mapped == null) {
        issues.add('invalid_operation');
        return null;
      }
      final rawPath = item['path'];
      final path = rawPath is String ? _parsePath(rawPath) : null;
      if (path == null) {
        issues.add('invalid_path');
        return null;
      }
      List<String>? from;
      if (mapped == VariablePatchOp.move) {
        final rawFrom = item['from'];
        from = rawFrom is String ? _parsePath(rawFrom) : null;
        if (from == null) {
          issues.add('invalid_path');
          return null;
        }
      }
      final value = item['value'];
      if (value != null && !_checkValue(value, issues)) return null;
      patches.add(
        VariablePatch(
          op: mapped,
          path: path,
          value: value == null ? null : _normalizeValue(value),
          from: from,
        ),
      );
    }
    if (patches.isEmpty) {
      issues.add('empty_patch');
      return null;
    }
    return patches;
  }

  static String _unfence(String raw) {
    var value = raw.trim();
    if (value.startsWith('```')) {
      value = value.substring(3);
      final line = value.indexOf('\n');
      value = line < 0 ? '' : value.substring(line + 1);
    }
    if (value.trimRight().endsWith('```')) {
      final end = value.lastIndexOf('```');
      value = value.substring(0, end);
    }
    return value.trim();
  }

  static List<String>? _parsePath(String raw) {
    if (raw.isEmpty || raw.length > 4096 || !raw.startsWith('/')) return null;
    final parts = raw.substring(1).split('/');
    if (parts.length > maxPathDepth) return null;
    final result = <String>[];
    for (final part in parts) {
      final value = part.replaceAll('~1', '/').replaceAll('~0', '~');
      if (value.length > maxPathSegment || _controls.hasMatch(value)) {
        return null;
      }
      result.add(value);
    }
    return List.unmodifiable(result);
  }

  static bool _checkValue(Object? value, List<String> issues) {
    final pending = <(Object?, int)>[(value, 0)];
    var nodes = 0;
    while (pending.isNotEmpty) {
      final (node, depth) = pending.removeLast();
      if (++nodes > maxValueNodes) {
        issues.add('value_too_large');
        return false;
      }
      if (depth > maxValueDepth) {
        issues.add('value_too_deep');
        return false;
      }
      if (node is Map<String, Object?>) {
        for (final entry in node.entries) {
          if (entry.key.length > maxPathSegment || _controls.hasMatch(entry.key)) {
            issues.add('invalid_value');
            return false;
          }
          pending.add((entry.value, depth + 1));
        }
      } else if (node is List<Object?>) {
        for (final item in node) {
          pending.add((item, depth + 1));
        }
      } else if (node != null && node is! String && node is! num && node is! bool) {
        issues.add('invalid_value');
        return false;
      }
    }
    return true;
  }

  static void _applyOne(Map<String, Object?> root, VariablePatch patch) {
    switch (patch.op) {
      case VariablePatchOp.set:
        _set(root, patch.path, patch.value);
      case VariablePatchOp.delta:
        _delta(root, patch.path, patch.value);
      case VariablePatchOp.insert:
        _insert(root, patch.path, patch.value);
      case VariablePatchOp.remove:
        _remove(root, patch.path);
      case VariablePatchOp.move:
        final from = patch.from;
        if (from == null) throw const _PatchFailure('missing_from');
        final value = _take(root, from);
        _set(root, patch.path, value);
    }
  }

  static void _set(Object? node, List<String> path, Object? value) {
    final key = path.first;
    final rest = path.sublist(1);
    if (node is Map<String, Object?>) {
      if (rest.isEmpty) {
        node[key] = value;
        return;
      }
      var child = node[key];
      if (child is! Map<String, Object?> && child is! List<Object?>) {
        child = _containerFor(rest.first);
        node[key] = child;
      }
      _set(child, rest, value);
      return;
    }
    if (node is List<Object?>) {
      if (rest.isEmpty) {
        if (key == '-') {
          node.add(value);
          return;
        }
        final index = _index(key, node.length, allowEnd: true);
        if (index == node.length) {
          node.add(value);
        } else {
          node[index] = value;
        }
        return;
      }
      final index = _index(key, node.length, allowEnd: false);
      var child = node[index];
      if (child is! Map<String, Object?> && child is! List<Object?>) {
        child = _containerFor(rest.first);
        node[index] = child;
      }
      _set(child, rest, value);
      return;
    }
    throw const _PatchFailure('path_missing');
  }

  static void _insert(Object? node, List<String> path, Object? value) {
    if (path.isEmpty) throw const _PatchFailure('invalid_path');
    final key = path.last;
    final parent = _parent(node, path.sublist(0, path.length - 1));
    if (parent is Map<String, Object?>) {
      parent[key] = value;
      return;
    }
    if (parent is List<Object?>) {
      if (key == '-') {
        parent.add(value);
        return;
      }
      final index = _index(key, parent.length, allowEnd: true);
      parent.insert(index, value);
      return;
    }
    throw const _PatchFailure('path_missing');
  }

  static void _remove(Object? node, List<String> path) {
    if (path.isEmpty) throw const _PatchFailure('invalid_path');
    final key = path.last;
    final parent = _parent(node, path.sublist(0, path.length - 1));
    if (parent is Map<String, Object?>) {
      if (!parent.containsKey(key)) throw const _PatchFailure('path_missing');
      parent.remove(key);
      return;
    }
    if (parent is List<Object?>) {
      parent.removeAt(_index(key, parent.length, allowEnd: false));
      return;
    }
    throw const _PatchFailure('path_missing');
  }

  static Object? _take(Object? node, List<String> path) {
    if (path.isEmpty) throw const _PatchFailure('invalid_path');
    final key = path.last;
    final parent = _parent(node, path.sublist(0, path.length - 1));
    if (parent is Map<String, Object?>) {
      if (!parent.containsKey(key)) throw const _PatchFailure('path_missing');
      return parent.remove(key);
    }
    if (parent is List<Object?>) {
      return parent.removeAt(_index(key, parent.length, allowEnd: false));
    }
    throw const _PatchFailure('path_missing');
  }

  static void _delta(Object? node, List<String> path, Object? value) {
    if (value is! num || !value.isFinite) {
      throw const _PatchFailure('delta_requires_number');
    }
    final current = _read(node, path);
    if (current is! num || !current.isFinite) {
      throw const _PatchFailure('delta_requires_number');
    }
    final sum = current + value;
    if (!sum.isFinite) throw const _PatchFailure('invalid_number');
    _set(node, path, sum);
  }

  static Object? _read(Object? node, List<String> path) {
    if (path.isEmpty) return node;
    final key = path.first;
    final rest = path.sublist(1);
    if (node is Map<String, Object?>) {
      if (!node.containsKey(key)) throw const _PatchFailure('path_missing');
      return _read(node[key], rest);
    }
    if (node is List<Object?>) {
      return _read(
        node[_index(key, node.length, allowEnd: false)],
        rest,
      );
    }
    throw const _PatchFailure('path_missing');
  }

  static Object? _parent(Object? node, List<String> path) {
    var current = node;
    for (final key in path) {
      if (current is Map<String, Object?>) {
        current = current[key];
      } else if (current is List<Object?>) {
        current = current[_index(key, current.length, allowEnd: false)];
      } else {
        throw const _PatchFailure('path_missing');
      }
    }
    if (current is Map<String, Object?> || current is List<Object?>) {
      return current;
    }
    throw const _PatchFailure('path_missing');
  }

  static Object _containerFor(String next) =>
      next == '-' ? <Object?>[] : <String, Object?>{};

  static int _index(String key, int length, {required bool allowEnd}) {
    final parsed = int.tryParse(key);
    if (parsed == null || parsed < 0) {
      throw const _PatchFailure('invalid_index');
    }
    final max = allowEnd ? length : length - 1;
    if (parsed > max) throw const _PatchFailure('index_out_of_range');
    return parsed;
  }

  static Map<String, Object?> _normalizeMap(Map<String, Object?> value) => {
    for (final entry in value.entries) entry.key: _normalizeValue(entry.value),
  };

  static Object? _normalizeValue(Object? value) {
    if (value is Map) {
      return <String, Object?>{
        for (final entry in value.entries)
          entry.key.toString(): _normalizeValue(entry.value),
      };
    }
    if (value is List) {
      return <Object?>[for (final item in value) _normalizeValue(item)];
    }
    return value;
  }

  static String _blank(String text, List<(int, int)> spans) {
    final buffer = StringBuffer();
    var cursor = 0;
    for (final (start, end) in spans) {
      buffer.write(text.substring(cursor, start));
      for (var i = start; i < end; i++) {
        buffer.write(text[i] == '\n' ? '\n' : ' ');
      }
      cursor = end;
    }
    buffer.write(text.substring(cursor));
    return buffer.toString();
  }

  static RegExpMatch? _matchFrom(RegExp pattern, String text, int from) {
    for (final match in pattern.allMatches(text)) {
      if (match.start >= from) return match;
    }
    return null;
  }
}

final class _PatchFailure implements Exception {
  const _PatchFailure(this.code);

  final String code;
}
