// 将外部插件的有界 JSON 描述编译为同步领域扩展，沿用宿主发布与租约撤销机制。
import 'dart:convert';

import 'package:nyx/core/storage/strict_json.dart';
import 'package:nyx/features/library/domain/models/nyx_card_native_blueprint.dart';
import 'package:nyx/features/plugins/domain/extensions/nyx_plugin_extensions.dart';
import 'package:nyx/features/rules/domain/models/variable_schema.dart';
import 'package:nyx/features/rules/domain/services/rule_import_detector.dart'
    show RuleImportDetector;
import 'package:nyx/features/stories/domain/models/chat_message.dart';
import 'package:nyx/features/stories/domain/models/chat_message_stream.dart';
import 'package:nyx/features/stories/domain/models/chat_message_visibility.dart';
import 'package:nyx/features/stories/domain/services/reply_variable_projection.dart'
    show MessageVariableProjector, MessageVariableView;
import 'package:nyx/features/stories/domain/models/chat_reply.dart';
import 'package:nyx/features/stories/domain/models/chat_turn.dart';
import 'package:nyx/features/stories/domain/models/variable_values.dart';

part 'nyx_declarative_patch_syntax.dart';
part 'nyx_declarative_rule_syntax.dart';
part 'nyx_declarative_hud_syntax.dart';

/// Pure synchronous compilers. Register their results through the SDK's normal
/// extension points; these factories publish nothing and own no session state.
///
/// Pattern prefixes and suffixes are escaped literals, with optional
/// case-insensitive matching; plugin-specific tokens stay in package data.
/// The optional syntax descriptor declares literal commands/JSON Patch or rule
/// import objects. It never runs plugin expressions or asynchronous callbacks.
///
/// Descriptors permit 256 JSON nodes / 4,096 string and key units. Runtime JSON
/// permits [maxJsonNodes] nodes / [maxJsonDepth] container levels /
/// [maxInputCodeUnits] string and key units. All lengths count UTF-16 units.
abstract final class NyxDeclarativeExtensions {
  static const maxInputCodeUnits = 1 << 30;
  static const maxPayloadCodeUnits = 1 << 30;
  static const maxBlocks = 1 << 30;
  static const maxJsonDepth = 256;
  static const maxJsonNodes = 1 << 30;
  static const maxDeclarations = 1 << 30;
  static const maxReplayTurns = 1 << 30;
  static const maxReplayRanges = 1 << 30;
  static const maxReplayBlocks = 1 << 30;
  static const maxReplayCodeUnits = 1 << 30;

  /// `{id, directivePattern: {prefix, suffix}}`.
  /// Payloads are object-root JSON merge patches: null removes a member, objects
  /// merge recursively, arrays/scalars replace. Root replacement is unsupported.
  /// Only selected, released ranges replay, including retained ranges in stopped
  /// or continuing replies. New releases append after existing ranges and
  /// require a complete reply. Each range validates/applies atomically. Invalid
  /// range metadata skips that reply; bad payloads skip their entire range.
  /// 超过聚合重放预算会抛出 StateError，调用方不能把基础树当作已完成投影。
  /// 简单合并描述拒绝无效基础 JSON；syntax 可显式选择保留无效基础树。
  /// endBefore 越界抛出 RangeError；成功投影返回分离的只读变量树。
  static NyxReplyVariableProjection replyVariableProjection(
    Map<String, Object?> spec,
  ) {
    final data = _descriptor(spec, {
      'id',
      'directivePattern',
      'syntax',
      'messageVariableKey',
    });
    final key = _optionalString(
      data,
      'messageVariableKey',
      VariableValues.maxKeyLength,
    );
    if (key != null) {
      try {
        VariableValues.checkKey(key);
      } on Object {
        throw const FormatException('Invalid message variable key');
      }
    }
    final syntax = data.containsKey('syntax')
        ? _PatchSyntax.read(data['syntax'])
        : null;
    final pattern = _BlockPattern.read(
      data['directivePattern'],
      inputLimit: syntax == null ? maxInputCodeUnits : _syntaxInputLimit,
      payloadLimit: syntax == null ? maxPayloadCodeUnits : _syntaxPayloadLimit,
    );
    return NyxReplyVariableProjection(
      id: _id(data),
      create: () => _MergeProjector(pattern, syntax, key),
      stripDirectives: syntax == null
          ? pattern.strip
          : (text) => syntax.strip(pattern, text),
    );
  }

  /// `{id, blockPattern?, nodeKind?, nodePath?: string[], feature?}`.
  /// Requires blockPattern or nodeKind; nodePath requires nodeKind and defaults
  /// to ['declarations']. Node kind matches the supplied kind or node['kind'].
  /// Payloads are arrays of `{key, value, increment?, defaultValue?, oldValue?,
  /// checksOldValue?}`. Keys are simple dot paths of at most 160 units; increments
  /// require finite numbers; defaults cannot also be increments or old checks.
  /// Nodes may hold an already-decoded array or a JSON string at nodePath.
  /// All blocks in one text, or all declarations in one node, succeed together.
  /// Invalid text remains unchanged with a warning; invalid owned nodes remain
  /// handled with a warning. feature labels successful extraction and defaults
  /// to 'declarative_variables'.
  static RuleImportBlockInterpreter ruleImportInterpreter(
    Map<String, Object?> spec,
  ) {
    final data = _descriptor(spec, {
      'id',
      'blockPattern',
      'nodeKind',
      'nodePath',
      'feature',
      'syntax',
    });
    if (data.containsKey('syntax')) {
      if (data.keys.any((key) => key != 'id' && key != 'syntax')) {
        throw const FormatException('Choose one rule import syntax');
      }
      return _SyntaxRuleInterpreter.read(_id(data), data['syntax']);
    }
    final pattern = data.containsKey('blockPattern')
        ? _BlockPattern.read(data['blockPattern'])
        : null;
    final kind = _optionalString(data, 'nodeKind', 128);
    if ((pattern == null && kind == null) ||
        (kind == null && data.containsKey('nodePath'))) {
      throw const FormatException('Expected blockPattern or nodeKind');
    }
    final rawPath = data.containsKey('nodePath')
        ? data['nodePath']
        : const <Object?>['declarations'];
    if (rawPath is! List || rawPath.length > 16) {
      throw const FormatException('Invalid nodePath');
    }
    final path = [for (final part in rawPath) _string(part, 128)];
    return _DeclarationInterpreter(
      _id(data),
      pattern,
      kind,
      List.unmodifiable(path),
      _optionalString(data, 'feature', 128),
    );
  }

  /// `{id, sourcePattern: {prefix, suffix}}`.
  /// Every block contains a JSON array of NyxCardStatusHudItem-shaped objects.
  /// Supports value, bar, badge, text and one-level groups, including the model's
  /// format/layout/visibility/template fields. Unknown fields are rejected.
  /// The combined tree permits 24 unique keys. Any invalid item/block returns
  /// null for the whole source; input without a block also returns null.
  static NativeStatusHudSource statusHudSource(Map<String, Object?> spec) {
    final data = _descriptor(spec, {'id', 'sourcePattern', 'variableMacro'});
    if (data.containsKey('variableMacro')) {
      if (data.containsKey('sourcePattern')) {
        throw const FormatException('Choose one HUD source syntax');
      }
      return _MacroHudSource.read(_id(data), data['variableMacro']);
    }
    return _HudSource(_id(data), _BlockPattern.read(data['sourcePattern']));
  }
}

Map<String, Object?> _descriptor(Map<String, Object?> spec, Set<String> keys) {
  _JsonBudget(maxNodes: 256, maxUnits: 4096).check(spec);
  return _object(spec, keys);
}

Map<String, Object?> _object(Object? value, Set<String> keys) {
  if (value is! Map ||
      value.keys.any((key) => key is! String || !keys.contains(key))) {
    throw const FormatException('Invalid descriptor fields');
  }
  return Map<String, Object?>.from(value);
}

String _string(Object? value, int max) {
  if (value is! String || value.trim().isEmpty || value.length > max) {
    throw const FormatException('Invalid string');
  }
  return value;
}

String _id(Map<String, Object?> data) => _string(data['id'], 128);

String? _optionalString(Map<String, Object?> data, String key, int max) =>
    data.containsKey(key) ? _string(data[key], max) : null;

bool _boolean(Map<String, Object?> data, String key, [bool fallback = false]) {
  if (!data.containsKey(key)) return fallback;
  final value = data[key];
  if (value is! bool) throw const FormatException('Expected boolean');
  return value;
}

/// Counts before freezing; this also rejects cycles and non-JSON Dart objects.
final class _JsonBudget {
  _JsonBudget({
    this.maxNodes = NyxDeclarativeExtensions.maxJsonNodes,
    this.maxUnits = NyxDeclarativeExtensions.maxInputCodeUnits,
  });
  final int maxNodes;
  final int maxUnits;
  var _nodes = 0;
  var _units = 0;

  void check(Object? value, [int depth = 0]) {
    if (++_nodes > maxNodes || depth > NyxDeclarativeExtensions.maxJsonDepth) {
      throw const FormatException('JSON structure limit exceeded');
    }
    if (value is String) {
      _units += value.length;
    } else if (value is Map) {
      for (final entry in value.entries) {
        final key = entry.key;
        if (key is! String) throw const FormatException('Non-string JSON key');
        _units += key.length;
        if (_units > maxUnits) {
          throw const FormatException('JSON text limit exceeded');
        }
        check(entry.value, depth + 1);
      }
    } else if (value is List) {
      for (final item in value) {
        check(item, depth + 1);
      }
    } else if (value != null &&
        value is! bool &&
        !(value is num && value.isFinite)) {
      throw const FormatException('Expected finite JSON data');
    }
    if (_units > maxUnits) {
      throw const FormatException('JSON text limit exceeded');
    }
  }
}

Object? _frozen(Object? value) {
  _JsonBudget().check(value);
  return freezeRuleValue(value);
}

Object? _decode(String text) {
  if (text.length > NyxDeclarativeExtensions.maxPayloadCodeUnits) {
    throw const FormatException('JSON payload limit exceeded');
  }
  // Bound nesting before invoking jsonDecode, including adversarial input.
  var depth = 0;
  var quoted = false;
  var escaped = false;
  for (final unit in text.codeUnits) {
    if (quoted) {
      if (escaped) {
        escaped = false;
      } else if (unit == 92) {
        escaped = true;
      } else if (unit == 34) {
        quoted = false;
      }
    } else if (unit == 34) {
      quoted = true;
    } else if (unit == 91 || unit == 123) {
      if (++depth > NyxDeclarativeExtensions.maxJsonDepth) {
        throw const FormatException('JSON nesting limit exceeded');
      }
    } else if (unit == 93 || unit == 125) {
      depth--;
    }
  }
  return _frozen(jsonDecode(text));
}

typedef _Block = ({int start, int end, String payload});

final class _BlockPattern {
  const _BlockPattern(
    this.prefix,
    this.suffix, {
    this.ignoreCase = false,
    this.inputLimit = NyxDeclarativeExtensions.maxInputCodeUnits,
    this.payloadLimit = NyxDeclarativeExtensions.maxPayloadCodeUnits,
  });
  final String prefix;
  final String suffix;
  final bool ignoreCase;
  final int inputLimit;
  final int payloadLimit;

  static _BlockPattern read(
    Object? value, {
    int inputLimit = NyxDeclarativeExtensions.maxInputCodeUnits,
    int payloadLimit = NyxDeclarativeExtensions.maxPayloadCodeUnits,
  }) {
    final data = _object(value, {'prefix', 'suffix', 'ignoreCase'});
    return _BlockPattern(
      _string(data['prefix'], 128),
      _string(data['suffix'], 128),
      ignoreCase: _boolean(data, 'ignoreCase'),
      inputLimit: inputLimit,
      payloadLimit: payloadLimit,
    );
  }

  int find(String text, String token, [int start = 0]) {
    if (!ignoreCase) return text.indexOf(token, start);
    final pattern = RegExp(RegExp.escape(token), caseSensitive: false);
    return pattern.allMatches(text, start).firstOrNull?.start ?? -1;
  }

  bool owns(String text) =>
      text.length <= inputLimit && find(text, prefix) >= 0;

  List<_Block> scan(String text) {
    if (text.length > inputLimit) {
      throw const FormatException('Input text limit exceeded');
    }
    final result = <_Block>[];
    var cursor = 0;
    while (true) {
      final start = find(text, prefix, cursor);
      if (start < 0) break;
      final payloadStart = start + prefix.length;
      final close = find(text, suffix, payloadStart);
      if (close < 0 ||
          close - payloadStart > payloadLimit ||
          result.length >= NyxDeclarativeExtensions.maxBlocks) {
        throw const FormatException('Invalid or oversized framed payload');
      }
      final end = close + suffix.length;
      result.add((
        start: start,
        end: end,
        payload: text.substring(payloadStart, close),
      ));
      cursor = end;
    }
    return result;
  }

  String without(String text, List<_Block> blocks) {
    final output = StringBuffer();
    var cursor = 0;
    for (final block in blocks) {
      output.write(text.substring(cursor, block.start));
      cursor = block.end;
    }
    output.write(text.substring(cursor));
    return output.toString();
  }

  List<_Block> scanRange(String text, ReplyVariableReleaseRange range) {
    if (text.length > inputLimit) {
      throw const FormatException('Input text limit exceeded');
    }
    final result = <_Block>[];
    var cursor = 0;
    while (true) {
      final start = find(text, prefix, cursor);
      if (start < 0 || start >= range.end) break;
      final payloadStart = start + prefix.length;
      final close = find(text, suffix, payloadStart);
      if (close < 0) throw const FormatException('Unclosed directive');
      final end = close + suffix.length;
      if (end > range.start) {
        if (start < range.start ||
            end > range.end ||
            close - payloadStart > payloadLimit ||
            result.length >= NyxDeclarativeExtensions.maxBlocks) {
          throw const FormatException('Directive crosses release boundary');
        }
        result.add((
          start: start,
          end: end,
          payload: text.substring(payloadStart, close),
        ));
      }
      cursor = end;
    }
    return result;
  }

  String strip(String text) {
    try {
      return without(text, scan(text));
    } on FormatException {
      return text;
    }
  }
}

bool _validRange(String text, ReplyVariableReleaseRange range) =>
    range.start >= 0 &&
    range.end > range.start &&
    range.end <= text.length &&
    _codePointBoundary(text, range.start) &&
    _codePointBoundary(text, range.end);

bool _codePointBoundary(String text, int offset) =>
    offset == 0 ||
    offset == text.length ||
    !(text.codeUnitAt(offset - 1) >= 0xd800 &&
        text.codeUnitAt(offset - 1) <= 0xdbff &&
        text.codeUnitAt(offset) >= 0xdc00 &&
        text.codeUnitAt(offset) <= 0xdfff);

bool _validRanges(ChatReply reply) {
  if (reply.variableReleaseRanges.length > ChatReply.maxVariableReleaseRanges) {
    return false;
  }
  var end = 0;
  for (final range in reply.variableReleaseRanges) {
    if (!_validRange(reply.text, range) || range.start < end) return false;
    end = range.end;
  }
  return true;
}

Map<String, Object?> _merge(
  Map<String, Object?> base,
  Map<String, Object?> patch,
) {
  final result = Map<String, Object?>.of(base);
  for (final entry in patch.entries) {
    final value = entry.value;
    if (value == null) {
      result.remove(entry.key);
    } else if (value is Map<String, Object?>) {
      final old = result[entry.key];
      result[entry.key] = _merge(
        old is Map<String, Object?> ? old : const {},
        value,
      );
    } else {
      result[entry.key] = value;
    }
  }
  return result;
}

final class _MergeProjector implements MessageVariableProjector {
  const _MergeProjector(this.pattern, this.syntax, this.messageKey);
  final _BlockPattern pattern;
  final _PatchSyntax? syntax;
  final String? messageKey;

  @override
  MessageVariableView? latestView(
    ChatMessageStream stream,
    List<ChatTurn> turns,
  ) {
    final key = messageKey;
    if (key == null || stream.turnLinks.length != turns.length) return null;
    final messages = stream.messages;
    var target = -1;
    for (var i = messages.length - 1; i >= 0; i--) {
      final record = messages[i];
      if (record.hidden || record.role != ChatMessageRole.assistant) continue;
      final stored = record.variables[record.swipeId];
      if (target < 0) {
        if (record.isOpening || stored.containsKey(key)) return null;
        target = i;
        continue;
      }
      if (!stored.containsKey(key)) continue;
      final seed = stored[key];
      if (seed is! Map<String, Object?>) return null;
      var next = seed;
      // 独立消息只提供持久化状态。仅关联回合的选中候选有正文发布范围。
      for (final (j, link) in stream.turnLinks.indexed) {
        final index = stream.indexOfId(link.assistantMessageId);
        if (index <= i || index > target || messages[index].hidden) continue;
        final turn = turns[j];
        final row = messages[index];
        if (turn.assistantVisibility == ChatMessageVisibility.deleted ||
            turn.assistantCandidateIds[turn.selectedReply] !=
                row.candidateIds[row.swipeId]) {
          continue;
        }
        final reply = turn.replies[turn.selectedReply];
        if (!_validRanges(reply)) continue;
        for (final range in reply.variableReleaseRanges) {
          try {
            next = _applyRange(next, reply.text, range);
          } on FormatException {
            // 片段失败时沿用上一份有效状态。
          }
        }
      }
      return (
        target: target,
        source: i,
        key: key,
        value: identical(next, seed) ? null : next,
      );
    }
    return null;
  }

  Map<String, Object?> _base(Map<String, Object?> value) => syntax == null
      ? _frozen(value) as Map<String, Object?>
      : _syntaxVariables(value);

  Map<String, Object?> _applyRange(
    Map<String, Object?> variables,
    String text,
    ReplyVariableReleaseRange range, [
    void Function(int count)? onBlocks,
  ]) {
    var next = variables;
    final active = syntax;
    // 命令语法以已发布片段为解析单元，续写中其他未发布正文不影响旧片段。
    final source = active == null
        ? text
        : text.substring(range.start, range.end);
    if (active != null &&
        (source.length > pattern.inputLimit ||
            utf8.encode(source).length > pattern.inputLimit)) {
      throw const FormatException('Input text limit exceeded');
    }
    final blocks = pattern.scanRange(
      source,
      active == null ? range : (start: 0, end: source.length),
    );
    onBlocks?.call(blocks.length);
    final operations = <_SyntaxPatch>[];
    for (final block in blocks) {
      if (active != null) {
        operations.addAll(active.parse(block.payload));
        if (operations.length > _syntaxPatchLimit) {
          throw const FormatException('Patch count limit exceeded');
        }
      } else {
        final patch = _decode(block.payload);
        if (patch is! Map<String, Object?>) {
          throw const FormatException('Merge patch root must be an object');
        }
        next = _merge(next, patch);
      }
    }
    if (active != null) {
      return operations.isEmpty ? next : active.apply(next, operations);
    }
    return _frozen(next) as Map<String, Object?>;
  }

  @override
  bool acceptsRelease({
    required Map<String, Object?> variables,
    required ChatTurn turn,
    required ReplyVariableReleaseRange range,
  }) {
    final reply = turn.replies[turn.selectedReply];
    if (turn.assistantVisibility == ChatMessageVisibility.deleted ||
        reply.status != ChatTurnStatus.complete ||
        !_validRanges(reply) ||
        !_validRange(reply.text, range) ||
        reply.variableReleaseRanges.length >=
            ChatReply.maxVariableReleaseRanges ||
        (reply.variableReleaseRanges.isNotEmpty &&
            range.start < reply.variableReleaseRanges.last.end)) {
      return false;
    }
    try {
      _applyRange(_base(variables), reply.text, range);
      return true;
    } on FormatException {
      return false;
    }
  }

  @override
  Map<String, Object?> project({
    required Map<String, Object?> base,
    required List<ChatTurn> turns,
    int? endBefore,
  }) {
    final end = endBefore ?? turns.length;
    if (end < 0 || end > turns.length) {
      throw RangeError.range(end, 0, turns.length, 'endBefore');
    }
    final Map<String, Object?> detached;
    try {
      detached = _base(base);
    } on FormatException {
      if (syntax?.preserveInvalidBase == true) return base;
      rethrow;
    }
    if (end > NyxDeclarativeExtensions.maxReplayTurns) {
      throw StateError('Reply variable replay turn budget exceeded');
    }
    var units = 0;
    var ranges = 0;
    for (var index = 0; index < end; index++) {
      final turn = turns[index];
      if (turn.assistantVisibility == ChatMessageVisibility.deleted) continue;
      final reply = turn.replies[turn.selectedReply];
      if (!_validRanges(reply) || reply.variableReleaseRanges.isEmpty) continue;
      units += syntax == null
          ? reply.text.length
          : reply.variableReleaseRanges.fold<int>(
              0,
              (sum, range) => sum + range.end - range.start,
            );
      ranges += reply.variableReleaseRanges.length;
      if (units > NyxDeclarativeExtensions.maxReplayCodeUnits ||
          ranges > NyxDeclarativeExtensions.maxReplayRanges) {
        throw StateError('Reply variable replay input budget exceeded');
      }
    }
    var next = detached;
    var blocks = 0;
    for (var index = 0; index < end; index++) {
      final turn = turns[index];
      if (turn.assistantVisibility == ChatMessageVisibility.deleted) continue;
      final reply = turn.replies[turn.selectedReply];
      if (!_validRanges(reply)) continue;
      for (final range in reply.variableReleaseRanges) {
        try {
          next = _applyRange(
            next,
            reply.text,
            range,
            (count) => blocks += count,
          );
          if (blocks > NyxDeclarativeExtensions.maxReplayBlocks) {
            throw StateError('Reply variable replay block budget exceeded');
          }
        } on FormatException {
          if (blocks > NyxDeclarativeExtensions.maxReplayBlocks) {
            throw StateError('Reply variable replay block budget exceeded');
          }
          // 无效片段不发布暂存补丁，后续有效片段仍按当前投影继续。
        }
      }
    }
    return next;
  }
}

final _declarationKey = RegExp(r'^[^\s.\[\]\x00]+(?:\.[^\s.\[\]\x00]+)*$');

List<RuleImportDeclaration> _declarations(Object? value) {
  if (value is! List ||
      value.length > NyxDeclarativeExtensions.maxDeclarations) {
    throw const FormatException('Expected bounded declaration array');
  }
  final declarations = <RuleImportDeclaration>[];
  for (final item in value) {
    final data = _object(item, {
      'key',
      'value',
      'increment',
      'defaultValue',
      'oldValue',
      'checksOldValue',
    });
    final key = _string(data['key'], 160);
    final increment = _boolean(data, 'increment');
    final defaultValue = _boolean(data, 'defaultValue');
    final checksOldValue = _boolean(data, 'checksOldValue');
    if (!data.containsKey('value') ||
        !_declarationKey.hasMatch(key) ||
        checksOldValue != data.containsKey('oldValue') ||
        (defaultValue && (increment || checksOldValue)) ||
        (increment && data['value'] is! num)) {
      throw const FormatException('Invalid variable declaration');
    }
    declarations.add(
      RuleImportDeclaration(
        key: key,
        value: data['value'],
        increment: increment,
        defaultValue: defaultValue,
        oldValue: data['oldValue'],
        checksOldValue: checksOldValue,
      ),
    );
  }
  return List.unmodifiable(declarations);
}

final class _DeclarationInterpreter implements RuleImportBlockInterpreter {
  const _DeclarationInterpreter(
    this.id,
    this.pattern,
    this.nodeKind,
    this.nodePath,
    this.feature,
  );
  @override
  final String id;
  final _BlockPattern? pattern;
  final String? nodeKind;
  final List<String> nodePath;
  final String? feature;

  List<String> _features(List<RuleImportDeclaration> declarations) =>
      declarations.isEmpty ? const [] : [feature ?? 'declarative_variables'];

  @override
  bool ownsText(String text) => pattern?.owns(text) ?? false;

  @override
  RuleImportBlockResult interpret(String text) {
    final active = pattern;
    if (active == null) return const RuleImportBlockResult();
    try {
      final blocks = active.scan(text);
      if (blocks.isEmpty) return const RuleImportBlockResult();
      final declarations = <RuleImportDeclaration>[];
      for (final block in blocks) {
        declarations.addAll(_declarations(_decode(block.payload)));
        if (declarations.length > NyxDeclarativeExtensions.maxDeclarations) {
          throw const FormatException('Declaration limit exceeded');
        }
      }
      return RuleImportBlockResult(
        remaining: active.without(text, blocks),
        declarations: List.unmodifiable(declarations),
        features: List.unmodifiable(_features(declarations)),
      );
    } on FormatException {
      return RuleImportBlockResult(
        remaining: text,
        warnings: const ['声明式变量块无效或超出上限，已保留原文。'],
      );
    }
  }

  @override
  RuleImportNodeResult interpretNode(
    Map node, {
    String? kind,
    String? label,
    String? content,
  }) {
    final expected = nodeKind;
    if (expected == null || (kind ?? node['kind']) != expected) {
      return const RuleImportNodeResult();
    }
    try {
      Object? payload = node;
      for (final part in nodePath) {
        if (payload is! Map || !payload.containsKey(part)) {
          throw const FormatException('Missing node payload');
        }
        payload = payload[part];
      }
      final declarations = _declarations(
        payload is String ? _decode(payload) : _frozen(payload),
      );
      return RuleImportNodeResult(
        handled: true,
        declarations: declarations,
        features: List.unmodifiable(_features(declarations)),
      );
    } on FormatException {
      return const RuleImportNodeResult(
        handled: true,
        warnings: ['声明式变量节点无效或超出上限。'],
      );
    }
  }
}

final class _HudSource implements NativeStatusHudSource {
  const _HudSource(this.id, this.pattern);
  @override
  final String id;
  final _BlockPattern pattern;

  @override
  bool ownsReplacement(String text) => pattern.owns(text);

  @override
  List<NyxCardStatusHudItem>? parse(String source) {
    try {
      final blocks = pattern.scan(source);
      if (blocks.isEmpty) return null;
      final budget = _HudBudget();
      final items = <NyxCardStatusHudItem>[];
      for (final block in blocks) {
        final payload = _decode(block.payload);
        if (payload is! List) {
          throw const FormatException('Expected HUD item array');
        }
        for (final item in payload) {
          items.add(_hudItem(item, budget));
        }
      }
      return List.unmodifiable(items);
    } on FormatException {
      return null;
    }
  }
}

final class _HudBudget {
  var nodes = 0;
  final keys = <String>{};

  void take(String key) {
    if (++nodes > NyxCardNativeBlueprint.maxStatusHudItems || !keys.add(key)) {
      throw const FormatException('HUD count or key limit exceeded');
    }
  }
}

double? _number(Map<String, Object?> data, String key) {
  if (!data.containsKey(key)) return null;
  final value = data[key];
  if (value is! num || !value.isFinite) {
    throw const FormatException('Expected finite number');
  }
  return value.toDouble();
}

NyxCardStatusHudFormat? _hudFormat(Object? value) {
  final data = _object(value, {'decimalPlaces', 'prefix', 'suffix'});
  final digits = data['decimalPlaces'];
  if (data.containsKey('decimalPlaces') && digits is! int) {
    throw const FormatException('Expected integer decimalPlaces');
  }
  String affix(String key) {
    if (!data.containsKey(key)) return '';
    final text = data[key];
    if (text is! String) throw const FormatException('Expected format text');
    return text;
  }

  return NyxCardStatusHudFormat(
    decimalPlaces: digits as int?,
    prefix: affix('prefix'),
    suffix: affix('suffix'),
  );
}

NyxCardStatusHudItem _hudItem(
  Object? value,
  _HudBudget budget, [
  int depth = 0,
]) {
  final data = _object(value, {
    'key',
    'label',
    'kind',
    'min',
    'max',
    'visibleWhen',
    'template',
    'format',
    'children',
    'layout',
    'collapsible',
    'initiallyExpanded',
  });
  final key = _string(data['key'], 64);
  budget.take(key);
  final kind = data.containsKey('kind')
      ? NyxCardStatusHudItemKind.tryParse(data['kind'])
      : NyxCardStatusHudItemKind.value;
  if (kind == null || (depth > 0 && kind == NyxCardStatusHudItemKind.group)) {
    throw const FormatException('Invalid or nested HUD kind');
  }
  final rawChildren = data.containsKey('children')
      ? data['children']
      : const <Object?>[];
  if (rawChildren is! List) {
    throw const FormatException('Expected HUD children');
  }
  final layout = switch (data['layout']) {
    'column' => NyxCardStatusHudLayout.column,
    'wrap' => NyxCardStatusHudLayout.wrap,
    null when !data.containsKey('layout') => NyxCardStatusHudLayout.column,
    _ => throw const FormatException('Invalid HUD layout'),
  };
  return NyxCardStatusHudItem(
    key: key,
    label: _string(data['label'], 80),
    kind: kind,
    min: _number(data, 'min'),
    max: _number(data, 'max'),
    visibleWhen: _optionalString(data, 'visibleWhen', 256),
    template: _optionalString(data, 'template', 512),
    format: data.containsKey('format') ? _hudFormat(data['format']) : null,
    children: [
      for (final item in rawChildren) _hudItem(item, budget, depth + 1),
    ],
    layout: layout,
    collapsible: _boolean(data, 'collapsible'),
    initiallyExpanded: _boolean(data, 'initiallyExpanded', true),
  );
}
