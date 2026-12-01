// 在规则导入中识别 MVU 的初始变量、声明式更新与 _.set 调用，转成核心可登记的变量声明。
import 'dart:convert';

import 'package:nyx/features/rules/domain/services/rule_import_detector.dart';

/// 只静态读取完整 JSON 更新块与字面量调用；表达式、脚本与未闭合块只给出提示，不执行内容。
final class MvuUpdateVariableInterpreter implements RuleImportBlockInterpreter {
  const MvuUpdateVariableInterpreter();

  static final _initTag = RegExp(r'\[initvar\]|<initvar>', caseSensitive: false);
  static final _initBlock = RegExp(
    r'\[initvar\]([\s\S]*?)\[/initvar\]|<initvar>([\s\S]*?)</initvar>',
    caseSensitive: false,
  );
  static final _updateTag = RegExp(r'<UpdateVariable>', caseSensitive: false);
  static final _updateBlock = RegExp(
    r'<UpdateVariable>([\s\S]*?)</UpdateVariable>',
    caseSensitive: false,
  );
  static final _setStart = RegExp(r'_\s*\.\s*set\s*\(');
  static final _additionalCommands = RegExp(
    r'_\s*\.\s*(?:assign|insert|remove|unset|delete|add)\s*\(',
  );
  static final _simplePath = RegExp(r'^[^\s.\[\]\x00]+(?:\.[^\s.\[\]\x00]+)*$');
  static final _yamlLine = RegExp(
    r'^( *)([^\s:#\[\]{}&*!|>][^:]*):(?:[ \t]+(.*)|\s*)$',
  );
  static final _identifierChar = RegExp(r'[A-Za-z0-9_$.]');
  static const _rootWrappers = {'stat_data', 'variables', 'mvu_data'};
  static const _unsupported = Object();

  @override
  String get id => 'update-variable';

  @override
  bool ownsText(String text) =>
      _initTag.hasMatch(text) ||
      _updateTag.hasMatch(text) ||
      _setStart.hasMatch(text);

  @override
  RuleImportBlockResult interpret(String text) {
    if (!ownsText(text)) return const RuleImportBlockResult();
    final declarations = <RuleImportDeclaration>[];
    final features = <String>[];
    final warnings = <String>[];
    for (final match in _initBlock.allMatches(text)) {
      features.add('mvu_initvar');
      _readInitBody(match[1] ?? match[2] ?? '', declarations, features, warnings);
    }
    for (final match in _updateBlock.allMatches(text)) {
      features.add('mvu_update_variable');
      _readUpdateBody(match[1] ?? '', declarations, warnings);
    }
    final remaining = text
        .replaceAll(_initBlock, ' ')
        .replaceAll(_updateBlock, ' ');
    if (_initTag.hasMatch(remaining)) {
      features.add('mvu_initvar');
      warnings.add('发现没有结束标记的 [initvar]；请提供完整块或世界书条目。');
    }
    if (_updateTag.hasMatch(remaining)) {
      features.add('mvu_update_variable');
      warnings.add('发现没有结束标记的 <UpdateVariable>；仅完整 JSON 更新块可转换。');
    }
    _readSets(remaining, declarations, features, warnings);
    return RuleImportBlockResult(
      remaining: remaining,
      declarations: declarations,
      features: features,
      warnings: warnings,
    );
  }

  @override
  RuleImportNodeResult interpretNode(
    Map node, {
    String? kind,
    String? label,
    String? content,
  }) {
    final declarations = <RuleImportDeclaration>[];
    final features = <String>[];
    final warnings = <String>[];
    var handled = false;
    if (content != null &&
        label != null &&
        _initTag.hasMatch(label) &&
        !_initBlock.hasMatch(content)) {
      features.add('mvu_initvar');
      _readInitBody(content, declarations, features, warnings);
      handled = true;
    }
    for (final entry in node.entries) {
      final key = entry.key;
      final value = entry.value;
      final isFields =
          (key == 'initvar' || (key == 'variables' && kind != 'helper')) &&
          value is Map;
      if (!isFields) continue;
      features.add('initvar_object');
      declarations.addAll(_fieldDeclarations(value, features, warnings));
      handled = true;
    }
    return RuleImportNodeResult(
      handled: handled,
      declarations: declarations,
      features: features,
      warnings: warnings,
    );
  }

  /// 初始变量正文：JSON 对象优先，其次简单 YAML 映射；`{` 开头的正文只按 JSON 读。
  void _readInitBody(
    String source,
    List<RuleImportDeclaration> declarations,
    List<String> features,
    List<String> warnings,
  ) {
    var body = _stripFence(source);
    final decoded = _decode(body);
    if (decoded is Map) {
      declarations.addAll(_fieldDeclarations(decoded, features, warnings));
      return;
    }
    if (body.startsWith('{')) {
      warnings.add('[initvar] 的 JSON 正文无法解析，请检查括号和逗号。');
      return;
    }
    final yaml = _simpleYaml(body);
    if (yaml != null && yaml.isNotEmpty) {
      declarations.addAll(_fieldDeclarations(yaml, features, warnings));
    } else {
      warnings.add('无法读取 [initvar]。支持 JSON 对象及简单 YAML 映射；请将复杂 YAML 转成 JSON。');
    }
  }

  List<RuleImportDeclaration> _fieldDeclarations(
    Map values,
    List<String> features,
    List<String> warnings,
  ) {
    if (_isLineSplitJson(values)) {
      features.add('mvu_corrupted_tree');
      warnings.add('发现旧版把 JSON 按行误拆的损坏变量树，已忽略；变量以 [initvar] 原文为准。');
      return const [];
    }
    final clean = _stripMeta(values) as Map;
    return [
      for (final entry in clean.entries)
        if (entry.key is String)
          RuleImportDeclaration(
            key: entry.key as String,
            value: entry.value,
            defaultValue: true,
          ),
    ];
  }

  void _readUpdateBody(
    String source,
    List<RuleImportDeclaration> declarations,
    List<String> warnings,
  ) {
    final body = _stripFence(source);
    final decoded = _decode(body);
    if (decoded is! Map) {
      warnings.add('<UpdateVariable> 只接受 JSON 对象；表达式与脚本内容未执行、未导入。');
      return;
    }
    _inspectDeclared(decoded, declarations, warnings);
  }

  void _inspectDeclared(
    Map updates,
    List<RuleImportDeclaration> declarations,
    List<String> warnings, [
    String prefix = '',
  ]) {
    for (final entry in updates.entries) {
      if (entry.key is! String) {
        warnings.add('声明式变量更新包含非文本键，已跳过。');
        continue;
      }
      var key = entry.key as String;
      if (prefix.isEmpty && _rootWrappers.contains(key)) {
        if (entry.value is Map) {
          _inspectDeclared(entry.value as Map, declarations, warnings);
        }
        continue;
      }
      key = prefix.isEmpty ? key : '$prefix.$key';
      final value = entry.value;
      if (value is Map && value.length == 1 && value.keys.single is String) {
        final operation = value.keys.single as String;
        final operand = value[operation];
        if (const {r'$set', 'set'}.contains(operation)) {
          declarations.add(_declaration(key, operand));
          continue;
        }
        if (const {r'$add', r'$increment', r'$增量'}.contains(operation)) {
          declarations.add(_declaration(key, operand, increment: true));
          continue;
        }
        warnings.add('变量 `$key` 使用不支持的更新操作 `$operation`，已跳过。');
        continue;
      }
      declarations.add(_declaration(key, value));
    }
  }

  /// 逐字面量扫描 `_.set`；对象前缀 `stat_data`/`variables`/`mvu_data` 只用于定位路径。
  void _readSets(
    String script,
    List<RuleImportDeclaration> declarations,
    List<String> features,
    List<String> warnings,
  ) {
    if (!_setStart.hasMatch(script)) return;
    if (_additionalCommands.hasMatch(script)) {
      warnings.add('仅支持静态 _.set；其他 MVU 更新命令已跳过。');
    }
    for (var index = 0; index < script.length;) {
      final char = script[index];
      final match = char == '_' &&
              (index == 0 || !_identifierChar.hasMatch(script[index - 1]))
          ? _setStart.matchAsPrefix(script, index)
          : null;
      if (char == '"' || char == "'" || char == '`') {
        index = _afterQuote(script, index);
      } else if (script.startsWith('//', index)) {
        final end = script.indexOf('\n', index + 2);
        index = end < 0 ? script.length : end + 1;
      } else if (script.startsWith('/*', index)) {
        final end = script.indexOf('*/', index + 2);
        index = end < 0 ? script.length : end + 2;
      } else if (match != null) {
        features.add('mvu_lodash_set');
        final call = _splitCall(script, match.end);
        if (call == null) {
          warnings.add('有 _.set 语句缺少右括号或参数过长，已跳过。');
          index = match.end;
        } else {
          _inspectSet(call.$1, declarations, warnings);
          index = call.$2;
        }
      } else {
        index++;
      }
    }
  }

  void _inspectSet(
    List<String> args,
    List<RuleImportDeclaration> declarations,
    List<String> warnings,
  ) {
    final offset =
        args.length == 3 && _rootWrappers.contains(args.first) ? 1 : 0;
    final checksOldValue = offset == 0 && args.length == 3;
    if (args.length != offset + 2 && !checksOldValue) {
      warnings.add('有 _.set 使用动态对象或不支持的参数，已跳过。');
      return;
    }
    final path = _literal(args[offset]);
    final value = _literal(args.last);
    final oldValue = checksOldValue ? _literal(args[1]) : _unsupported;
    if (path is! String ||
        path.length > 160 ||
        !_simplePath.hasMatch(path) ||
        identical(value, _unsupported) ||
        (checksOldValue && identical(oldValue, _unsupported))) {
      warnings.add('有 _.set 使用动态表达式或非点分隔路径，已跳过。');
      return;
    }
    declarations.add(
      RuleImportDeclaration(
        key: path.startsWith('stat_data.')
            ? path.substring('stat_data.'.length)
            : path,
        value: value,
        oldValue: checksOldValue ? oldValue : null,
        checksOldValue: checksOldValue,
      ),
    );
  }

  static RuleImportDeclaration _declaration(
    String key,
    Object? value, {
    bool increment = false,
  }) => RuleImportDeclaration(
    key: key.startsWith('stat_data.')
        ? key.substring('stat_data.'.length)
        : key,
    value: value,
    increment: increment,
  );

  static String _stripFence(String source) {
    var body = source.trim();
    if (body.startsWith('```') && body.endsWith('```')) {
      final firstLine = body.indexOf('\n');
      if (firstLine > 0 && firstLine < body.length - 3) {
        body = body.substring(firstLine + 1, body.length - 3).trim();
      }
    }
    return body;
  }

  static Object? _decode(String text) {
    try {
      return jsonDecode(text);
    } on FormatException {
      return _unsupported;
    }
  }

  /// 旧版按行拆 JSON 的树：键全部带引号，且有值是孤立的 `{` 或 `[`。
  static bool _isLineSplitJson(Map values) =>
      values.isNotEmpty &&
      values.keys.every((key) => key is String && key.startsWith('"')) &&
      values.values.any((value) => value == '{' || value == '[');

  /// 递归剥除 MVU 的 `$meta` 元数据键。
  static Object? _stripMeta(Object? node) {
    if (node is Map) {
      return {
        for (final entry in node.entries)
          if (entry.key != r'$meta') entry.key: _stripMeta(entry.value),
      };
    }
    if (node is List) return [for (final item in node) _stripMeta(item)];
    return node;
  }

  static int _afterQuote(String text, int index) {
    final quote = text[index++];
    while (index < text.length) {
      final char = text[index++];
      if (char == quote) return index;
      if (char == '\\' && index < text.length) index++;
    }
    return index;
  }

  static (List<String>, int)? _splitCall(String text, int start) {
    final args = <String>[];
    final stack = <String>[')'];
    var argStart = start;
    for (
      var index = start;
      index < text.length && index - start <= 8192;
      index++
    ) {
      final char = text[index];
      if (char == '"' || char == "'" || char == '`') {
        index = _afterQuote(text, index) - 1;
      } else if (char == '(' || char == '[' || char == '{') {
        stack.add(switch (char) {
          '(' => ')',
          '[' => ']',
          _ => '}',
        });
      } else if (char == ')' || char == ']' || char == '}') {
        if (stack.removeLast() != char) return null;
        if (stack.isEmpty) {
          args.add(text.substring(argStart, index).trim());
          return (args, index + 1);
        }
      } else if (char == ',' && stack.length == 1) {
        args.add(text.substring(argStart, index).trim());
        argStart = index + 1;
      }
    }
    return null;
  }

  static Object? _literal(String raw) {
    final value = _decode(raw);
    if (!identical(value, _unsupported)) return value;
    if (raw.length < 2 || !raw.startsWith("'") || !raw.endsWith("'")) {
      return _unsupported;
    }
    final buffer = StringBuffer();
    for (var i = 1; i < raw.length - 1; i++) {
      final ch = raw[i];
      if (ch == "'" || ch == '\n' || ch == '\r') return _unsupported;
      if (ch != '\\') {
        buffer.write(ch);
        continue;
      }
      if (++i >= raw.length - 1) return _unsupported;
      final escape = switch (raw[i]) {
        "'" || '"' || '\\' => raw[i],
        'n' => '\n',
        'r' => '\r',
        't' => '\t',
        _ => null,
      };
      if (escape == null) return _unsupported;
      buffer.write(escape);
    }
    return buffer.toString();
  }

  static Map<String, Object?>? _simpleYaml(String body) {
    final root = <String, Object?>{};
    final stack = <({int indent, Map<String, Object?> map})>[];
    Map<String, Object?>? pending;
    for (final raw in body.split('\n')) {
      final line = raw.trimRight();
      if (line.isEmpty || line.trimLeft().startsWith('#')) continue;
      final match = _yamlLine.firstMatch(line);
      if (match == null) return null;
      final indent = match[1]!.length;
      if (stack.isEmpty) {
        stack.add((indent: indent, map: root));
      } else if (indent > stack.last.indent) {
        if (pending == null || stack.length >= 32) return null;
        stack.add((indent: indent, map: pending));
      } else {
        while (stack.isNotEmpty && indent < stack.last.indent) {
          stack.removeLast();
        }
        if (stack.isEmpty || indent != stack.last.indent) return null;
      }
      final rawKey = match[2]!.trim();
      final parsedKey = _literal(rawKey);
      final key = parsedKey is String ? parsedKey : rawKey;
      if (key.isEmpty || stack.last.map.containsKey(key)) return null;
      final value = _stripYamlComment(match[3] ?? '').trim();
      if (value.isEmpty) {
        pending = <String, Object?>{};
        stack.last.map[key] = pending;
      } else {
        pending = null;
        final parsed = _literal(value);
        if (!identical(parsed, _unsupported)) {
          stack.last.map[key] = parsed;
        } else if (RegExp(r'''^[^\s\[\]{}&*!|>"'`%@]|^$''').hasMatch(value) &&
            !value.contains(': ')) {
          stack.last.map[key] = value;
        } else {
          return null;
        }
      }
    }
    return root;
  }

  static String _stripYamlComment(String value) {
    for (var index = 0; index < value.length; index++) {
      if (value[index] == '"' || value[index] == "'") {
        index = _afterQuote(value, index) - 1;
      } else if (value[index] == '#' &&
          (index == 0 || value[index - 1] == ' ')) {
        return value.substring(0, index);
      }
    }
    return value;
  }
}
