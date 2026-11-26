// 展开名字、角色字段、时间、随机、变量宏，并按当前请求提供的命名世界书插槽取值。
import 'dart:math';

import '../models/macro_context.dart';
import 'macro_variable_resolver.dart';
import 'template_evaluator.dart';

/// Replaces every macro the app understands and leaves all other text alone.
///
/// Names are case-insensitive and may be nested, as in
/// `{{random::{{user}}::{{char}}}}`. An unknown macro stays as written, apart
/// from known macros inside it, because a later stage or the model itself may
/// be its real reader. `\{\{` and `\}\}` produce literal double braces.
///
/// [onValue] rewrites what each macro of [text] itself stands for, nested
/// ones included in it, before it joins the surrounding text.
/// [variables] enables synchronous variable macros without extending the
/// text-only MacroContext. It owns write permission and persistence scheduling.
/// [outlets] supplies this attempt's final worldbook text. Null leaves outlet
/// macros untouched; an empty map resolves them to empty during activation.
String expandMacros(
  String text,
  MacroContext context, {
  String Function(String value)? onValue,
  MacroVariableResolver? variables,
  Map<String, String>? outlets,
  Map<String, Object?>? templateVariables,
}) {
  if (templateVariables != null && text.contains('<%')) {
    text = const TemplateEvaluator().evaluate(text, templateVariables);
  }
  if (!_mayContainMacros.hasMatch(text)) {
    return text;
  }
  if (outlets != null) {
    text = text.replaceAllMapped(
      RegExp(r'\{\{\s*outlet::(.*?)\s*\}\}', caseSensitive: false),
      (match) {
        final outlet = match[1]!.trim();
        return outlets[outlet] ?? '';
      },
    );
  }
  return _Expansion(context, _modernize(text), onValue, variables, outlets).run();
}

final _mayContainMacros = RegExp(
  r'\{\{|\\\{\\\{|\\\}\\\}|<(?:user|bot|char)>',
  caseSensitive: false,
);
final _legacyUser = RegExp('<user>', caseSensitive: false);
final _legacyChar = RegExp('<(?:bot|char)>', caseSensitive: false);
final _legacyTime = RegExp(r'\{\{time_(UTC[+-]\d+)\}\}', caseSensitive: false);
final _name = RegExp(r'^[A-Za-z_][A-Za-z0-9_]*');
final _digits = RegExp(r'^\d+$');
final _trimMarker = RegExp(
  r'(?:\r?\n)*\{\{trim\}\}(?:\r?\n)*',
  caseSensitive: false,
);
final _utcOffset = RegExp(r'^UTC([+-]\d{1,2})$', caseSensitive: false);
final _diceFormula = RegExp(
  r'^(\d*)d(\d+)(?:([+-])(\d+))?$',
  caseSensitive: false,
);
const _weekdays = ['星期一', '星期二', '星期三', '星期四', '星期五', '星期六', '星期日'];

/// Macros that read what follows their name; any other name must stand alone.
const _takesArguments = {
  'comment',
  'newline',
  'space',
  'reverse',
  'random',
  'pick',
  'roll',
  'time',
  'outlet',
};

const _variableArgumentCounts = {
  'getvar': 1,
  'setvar': 2,
  'getglobalvar': 1,
  'setglobalvar': 2,
  'incvar': 1,
  'decvar': 1,
  'incglobalvar': 1,
  'decglobalvar': 1,
  'get_message_variable': 1,
};

/// Rewrites the spellings older cards use into the current ones.
String _modernize(String text) => text
    .replaceAllMapped(_legacyTime, (match) => '{{time::${match[1]}}}')
    .replaceAll(_legacyUser, '{{user}}')
    .replaceAll(_legacyChar, '{{char}}');

final class _Expansion {
  _Expansion(this.context, this.source, this.onValue, this.variables, this.outlets);

  /// Nested values and arguments deeper than this stay unexpanded.
  static const maxDepth = 12;

  /// Bounds the work one text can demand, whatever a card contains.
  static const maxEvaluations = 16384;
  static const maxOutputLength = 1024 * 1024;

  final MacroContext context;
  final String source;
  final String Function(String value)? onValue;
  final MacroVariableResolver? variables;
  final Map<String, String>? outlets;
  final _active = <String>{};
  var _evaluations = 0;
  var _produced = 0;
  Random? _generator;

  Random get _random => _generator ??=
      context.random ??
      (context.repeatable
          ? _RepeatableRandom(_hash('${context.stableSeed}\n$source'))
          : Random());

  String run() => _expand(source, 0, '')
      .replaceAll(_trimMarker, '')
      .replaceAll(r'\{\{', '{{')
      .replaceAll(r'\}\}', '}}');

  String _expand(String text, int depth, String path) {
    final closes = _pairs(text);
    if (closes.isEmpty) {
      return text;
    }
    final output = StringBuffer();
    var index = 0;
    while (true) {
      final open = text.indexOf('{{', index);
      if (open < 0) {
        break;
      }
      final close = closes[open];
      if (close == null) {
        // An opening without its own closing is ordinary text.
        output.write(text.substring(index, open + 1));
        index = open + 1;
        continue;
      }
      output.write(text.substring(index, open));
      final value = _evaluate(
        text.substring(open + 2, close),
        depth,
        '$path/$open',
      );
      output.write(value ?? text.substring(open, close + 2));
      index = close + 2;
    }
    output.write(text.substring(index));
    return output.toString();
  }

  /// Start of every `{{` in [text] mapped to the start of the `}}` closing it.
  ///
  /// In `{{{char}}}` the innermost pair is the macro and the outer braces are
  /// ordinary text.
  static Map<int, int> _pairs(String text) {
    final pairs = <int, int>{};
    final open = <int>[];
    for (var index = 0; index < text.length - 1; index++) {
      if (text.startsWith('{{', index)) {
        if (text.startsWith('{', index + 2)) {
          continue;
        }
        open.add(index++);
      } else if (text.startsWith('}}', index) && open.isNotEmpty) {
        pairs[open.removeLast()] = index++;
      }
    }
    return pairs;
  }

  /// The replacement for one macro body, or null to keep it as written.
  String? _evaluate(String body, int depth, String path) {
    final content = body.trim();
    if (content.startsWith('//')) {
      return '';
    }
    if (depth > maxDepth ||
        ++_evaluations > maxEvaluations ||
        _produced > maxOutputLength) {
      return null;
    }
    final match = _name.firstMatch(content);
    final name = match?[0]!.toLowerCase();
    final variableMacro = variables != null &&
        _variableArgumentCounts.containsKey(name);
    final rest = match == null
        ? ''
        : (variableMacro ? body.trimLeft() : content).substring(match.end);
    final List<String>? arguments;
    if (rest.isEmpty) {
      arguments = const [];
    } else if (rest.startsWith('::')) {
      arguments = _split(rest.substring(2));
    } else if (rest.startsWith(':')) {
      arguments = [rest.substring(1)];
    } else if (rest.trimLeft().length < rest.length) {
      arguments = [rest.trimLeft()];
    } else {
      arguments = null;
    }
    if (variableMacro) {
      if (arguments == null ||
          arguments.length != _variableArgumentCounts[name]) {
        return '{{$body}}';
      }
      final expanded = [
        for (var index = 0; index < arguments.length; index++)
          _expand(arguments[index], depth + 1, '$path:$index'),
      ];
      final result = variables!.resolve(name!, expanded);
      if (result == null) {
        // Resolver rejection must keep the macro while retaining the one
        // argument expansion already performed above; falling through to
        // _expand(body) would execute nested write macros a second time.
        final rendered = '${match![0]}::${expanded.join('::')}';
        return '{{$rendered}}';
      }
      _produced += result.length;
      return depth == 0 ? onValue?.call(result) ?? result : result;
    }
    final known =
        name != null &&
        arguments != null &&
        (arguments.isEmpty || _takesArguments.contains(name));
    final result = known ? _resolve(name, arguments, depth, path) : null;
    if (result == null) {
      return '{{${_expand(body, depth + 1, path)}}}';
    }
    _produced += result.length;
    // The trim marker is no value; it is resolved once everything else is.
    return depth == 0 && name != 'trim'
        ? onValue?.call(result) ?? result
        : result;
  }

  /// The value of a well-formed macro, or null when its name is unknown.
  String? _resolve(
    String name,
    List<String> arguments,
    int depth,
    String path,
  ) {
    String argument() => arguments.isEmpty
        ? ''
        : _expand(arguments.first, depth + 1, '$path:0').trim();
    return switch (name) {
      'user' || 'notchar' => context.userName,
      'char' || 'group' || 'charifnotgroup' => context.charName,
      'comment' || 'noop' => '',
      'newline' => '\n' * _count(argument()),
      'space' => ' ' * _count(argument()),
      // Reaches past its own braces, so it is resolved after everything else.
      'trim' => '{{trim}}',
      'reverse' => String.fromCharCodes(argument().runes.toList().reversed),
      'random' => _choose(arguments, depth, path, stable: false),
      'pick' => _choose(arguments, depth, path, stable: true),
      'roll' => _roll(argument()),
      'time' => _time(argument()),
      'outlet' => outlets == null || arguments.length != 1
          ? null : outlets![argument()] ?? '',
      'isotime' => _clock(context.now()),
      'date' => _date(context.now()),
      'isodate' => _isoDate(context.now()),
      'weekday' => _weekdays[context.now().weekday - 1],
      _ => _value(name, depth, path),
    };
  }

  String? _value(String name, int depth, String path) {
    final canonical = MacroValue.aliases[name];
    if (canonical == null) {
      return null;
    }
    final value = context.values[canonical];
    // A value that refers back to itself contributes nothing further.
    if (value == null || !_active.add(canonical)) {
      return '';
    }
    try {
      return _expand(_modernize(value), depth + 1, '$path@$canonical').trim();
    } finally {
      _active.remove(canonical);
    }
  }

  /// Splits on `::` that is not inside a nested macro.
  static List<String> _split(String text) {
    final parts = <String>[];
    var depth = 0;
    var start = 0;
    for (var index = 0; index < text.length - 1; index++) {
      if (text.startsWith('{{', index)) {
        depth++;
        index++;
      } else if (text.startsWith('}}', index)) {
        if (depth > 0) {
          depth--;
        }
        index++;
      } else if (depth == 0 && text.startsWith('::', index)) {
        parts.add(text.substring(start, index));
        start = index + 2;
        index++;
      }
    }
    parts.add(text.substring(start));
    return parts;
  }

  String _choose(
    List<String> arguments,
    int depth,
    String path, {
    required bool stable,
  }) {
    // The older `{{random:a,b}}` form carries its whole list in one argument.
    final items = arguments.length == 1
        ? [
            for (final item
                in arguments.single.replaceAll(r'\,', '\u0000').split(','))
              item.replaceAll('\u0000', ','),
          ]
        : arguments;
    if (items.isEmpty) {
      return '';
    }
    final index = stable
        ? _hash('${context.stableSeed}\n$source\n$path') % items.length
        : _random.nextInt(items.length);
    return _expand(items[index], depth + 1, '$path#$index').trim();
  }

  String _roll(String formula) {
    final match = _diceFormula.firstMatch(
      _digits.hasMatch(formula) ? '1d$formula' : formula,
    );
    if (match == null) {
      return '';
    }
    final count = match[1]!.isEmpty ? 1 : int.tryParse(match[1]!) ?? 0;
    final sides = int.tryParse(match[2]!) ?? 0;
    final modifier = int.tryParse(match[4] ?? '0') ?? 0;
    if (count < 1 || count > 100 || sides < 1 || sides > 1000000) {
      return '';
    }
    var total = match[3] == '-' ? -modifier : modifier;
    for (var roll = 0; roll < count; roll++) {
      total += _random.nextInt(sides) + 1;
    }
    return '$total';
  }

  String _time(String offset) {
    final match = _utcOffset.firstMatch(offset);
    if (match == null) {
      return _clock(context.now());
    }
    return _clock(
      context.now().toUtc().add(Duration(hours: int.parse(match[1]!))),
    );
  }

  static int _count(String value) => (int.tryParse(value) ?? 1).clamp(0, 256);

  static String _two(int value) => value.toString().padLeft(2, '0');

  static String _clock(DateTime time) =>
      '${_two(time.hour)}:${_two(time.minute)}';

  static String _date(DateTime time) =>
      '${time.year}年${time.month}月${time.day}日';

  static String _isoDate(DateTime time) =>
      '${time.year.toString().padLeft(4, '0')}-'
      '${_two(time.month)}-${_two(time.day)}';

  /// FNV-1a over UTF-16 units; only needs to be stable, not secure.
  static int _hash(String value) {
    var hash = 0x811c9dc5;
    for (final unit in value.codeUnits) {
      hash = ((hash ^ unit) * 0x01000193) & 0xffffffff;
    }
    return hash;
  }
}

/// Xorshift generator whose sequence depends on the seed alone, never on the
/// SDK version, so a repeatable expansion survives app updates.
final class _RepeatableRandom implements Random {
  _RepeatableRandom(int seed) : _state = seed == 0 ? 0x9e3779b9 : seed;

  int _state;

  int _next() {
    var value = _state;
    value ^= (value << 13) & 0xffffffff;
    value ^= value >> 17;
    value ^= (value << 5) & 0xffffffff;
    return _state = value;
  }

  @override
  int nextInt(int max) => _next() % max;

  @override
  double nextDouble() => _next() / 0x100000000;

  @override
  bool nextBool() => _next().isOdd;
}
